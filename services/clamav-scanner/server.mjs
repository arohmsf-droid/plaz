import http from 'node:http';
import net from 'node:net';
import crypto from 'node:crypto';

const PORT = Number(process.env.PORT || 8080);
const HOST = process.env.HOST || '0.0.0.0';
const CLAMD_HOST = process.env.CLAMD_HOST || '127.0.0.1';
const CLAMD_PORT = Number(process.env.CLAMD_PORT || 3310);
const API_KEY = (process.env.MALWARE_SCANNER_API_KEY || '').trim();
const MAX_BYTES = Number(process.env.MAX_SCAN_BYTES || 16 * 1024 * 1024);
const TIMEOUT_MS = Number(process.env.CLAMD_TIMEOUT_MS || 10000);

const ALLOWED_MIMES = new Set([
  'application/pdf',
  'image/jpeg',
  'image/png',
  'image/webp',
  'application/octet-stream',
]);

function timingSafeMatch(a, b) {
  if (!a || !b) return false;
  const bufA = Buffer.from(a);
  const bufB = Buffer.from(b);
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

export function sendClamdPing(host = CLAMD_HOST, port = CLAMD_PORT, timeoutMs = 3000) {
  return new Promise((resolve, reject) => {
    const sock = net.createConnection({ host, port });
    let data = '';
    sock.setTimeout(timeoutMs);
    sock.on('connect', () => sock.write('zPING\0'));
    sock.on('data', (chunk) => { data += chunk.toString('utf8'); });
    sock.on('end', () => resolve(data.trim().replace(/\0/g, '')));
    sock.on('timeout', () => { sock.destroy(); reject(new Error('clamd ping timeout')); });
    sock.on('error', reject);
  });
}

export function scanWithClamd(buffer, host = CLAMD_HOST, port = CLAMD_PORT, timeoutMs = TIMEOUT_MS) {
  return new Promise((resolve, reject) => {
    const sock = net.createConnection({ host, port });
    let settled = false;
    let resp = '';

    const finish = (err, result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      sock.destroy();
      if (err) reject(err);
      else resolve(result);
    };

    const timer = setTimeout(() => finish(new Error('clamd scan timeout')), timeoutMs);
    sock.on('error', (err) => finish(err));

    sock.on('connect', () => {
      sock.write('zINSTREAM\0');
      const chunkSize = 64 * 1024;
      for (let off = 0; off < buffer.length; off += chunkSize) {
        const slice = buffer.subarray(off, Math.min(off + chunkSize, buffer.length));
        const lenBuf = Buffer.alloc(4);
        lenBuf.writeUInt32BE(slice.length, 0);
        sock.write(lenBuf);
        sock.write(slice);
      }
      sock.write(Buffer.alloc(4, 0));
    });

    sock.on('data', (chunk) => { resp += chunk.toString('utf8'); });
    sock.on('end', () => {
      const cleaned = resp.replace(/\0/g, '').trim();
      if (/^stream:\s*OK$/i.test(cleaned)) {
        return finish(null, { status: 'clean', engine: 'clamav' });
      }
      const match = cleaned.match(/^stream:\s*(.+?)\s+FOUND$/i);
      if (match) {
        return finish(null, { status: 'quarantined', engine: 'clamav', signature: match[1] });
      }
      return finish(new Error(`Unexpected clamd response: ${cleaned || '<empty>'}`));
    });
  });
}

export function createScannerServer(options = {}) {
  const apiKey = (options.apiKey ?? API_KEY).trim();
  const clamdHost = options.clamdHost ?? CLAMD_HOST;
  const clamdPort = options.clamdPort ?? CLAMD_PORT;
  const timeoutMs = options.timeoutMs ?? TIMEOUT_MS;
  const maxBytes = options.maxBytes ?? MAX_BYTES;

  return http.createServer(async (req, res) => {
    if (req.method === 'GET' && req.url === '/health') {
      try {
        const pong = await sendClamdPing(clamdHost, clamdPort, 3000);
        const ok = pong === 'PONG';
        return sendJson(res, ok ? 200 : 503, { ok, engine: 'clamav', clamd: pong || 'UNAVAILABLE' });
      } catch (err) {
        return sendJson(res, 503, { ok: false, engine: 'clamav', error: err instanceof Error ? err.message : 'Ping error' });
      }
    }

    if (req.method !== 'POST' || req.url !== '/scan') {
      return sendJson(res, 404, { status: 'scan_failed', engine: 'clamav', error: 'Not Found' });
    }

    if (!apiKey) {
      return sendJson(res, 503, { status: 'scan_failed', engine: 'clamav', error: 'Scanner API key not configured' });
    }

    const auth = req.headers.authorization || '';
    const expected = `Bearer ${apiKey}`;
    if (!timingSafeMatch(auth, expected)) {
      return sendJson(res, 401, { status: 'scan_failed', engine: 'clamav', error: 'Unauthorized' });
    }

    const contentType = String(req.headers['content-type'] || '').split(';')[0].trim().toLowerCase();
    if (contentType && !ALLOWED_MIMES.has(contentType)) {
      return sendJson(res, 415, { status: 'scan_failed', engine: 'clamav', error: `Unsupported media type: ${contentType}` });
    }

    const chunks = [];
    let total = 0;
    try {
      for await (const chunk of req) {
        total += chunk.length;
        if (total > maxBytes) {
          return sendJson(res, 413, { status: 'scan_failed', engine: 'clamav', error: 'Payload exceeds maximum scan limit' });
        }
        chunks.push(chunk);
      }
      const buffer = Buffer.concat(chunks);
      if (buffer.length === 0) {
        return sendJson(res, 400, { status: 'scan_failed', engine: 'clamav', error: 'Empty payload' });
      }
      const result = await scanWithClamd(buffer, clamdHost, clamdPort, timeoutMs);
      return sendJson(res, 200, result);
    } catch (err) {
      return sendJson(res, 503, {
        status: 'scan_failed',
        engine: 'clamav',
        error: err instanceof Error ? err.message : 'Scanner error',
      });
    }
  });
}

if (import.meta.url === `file://${process.argv[1]}` || (process.argv[1] && process.argv[1].endsWith('server.mjs'))) {
  const server = createScannerServer();
  server.listen(PORT, HOST, () => {
    console.log(`PLAZ ClamAV scanner listening on http://${HOST}:${PORT} (fail-closed)`);
  });
}
