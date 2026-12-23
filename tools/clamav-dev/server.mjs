import http from 'node:http';
import net from 'node:net';
import { timingSafeEqual } from 'node:crypto';

const PORT = Number(process.env.PORT ?? 8088);
const HOST = process.env.HOST ?? '127.0.0.1';
const CLAMD_HOST = process.env.CLAMD_HOST ?? '127.0.0.1';
const CLAMD_PORT = Number(process.env.CLAMD_PORT ?? 3310);
const CLAMD_TIMEOUT_MS = Number(process.env.CLAMD_TIMEOUT_MS ?? 8000);
const MAX_BYTES = Number(process.env.MAX_SCAN_BYTES ?? 16 * 1024 * 1024);
const API_KEY = (process.env.MALWARE_SCANNER_API_KEY ?? '').trim();

const ALLOWED_MIMES = new Set([
  'application/pdf',
  'image/jpeg',
  'image/png',
  'image/webp',
  'application/octet-stream',
]);

function constantTimeEquals(a, b) {
  const bufA = Buffer.from(a);
  const bufB = Buffer.from(b);
  if (bufA.length !== bufB.length) return false;
  return timingSafeEqual(bufA, bufB);
}

function sendJson(res, statusCode, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(statusCode, {
    'Content-Type': 'application/json',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

export function pingClamd(host = CLAMD_HOST, port = CLAMD_PORT, timeoutMs = 2000) {
  return new Promise((resolve) => {
    const socket = net.createConnection({ host, port });
    let data = '';
    const timer = setTimeout(() => {
      socket.destroy();
      resolve(false);
    }, timeoutMs);
    socket.on('connect', () => socket.write('zPING\0'));
    socket.on('data', (chunk) => {
      data += chunk.toString('utf8');
      if (data.includes('PONG')) {
        clearTimeout(timer);
        socket.end();
        resolve(true);
      }
    });
    socket.on('error', () => {
      clearTimeout(timer);
      resolve(false);
    });
  });
}

export function scanBufferWithClamd(bytes, host = CLAMD_HOST, port = CLAMD_PORT, timeoutMs = CLAMD_TIMEOUT_MS) {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection({ host, port });
    let settled = false;
    let reply = '';

    const finish = (err, result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      socket.destroy();
      if (err) reject(err);
      else resolve(result);
    };

    const timer = setTimeout(() => finish(new Error('clamd scan timeout')), timeoutMs);

    socket.on('error', (err) => finish(err));

    socket.on('connect', () => {
      socket.write('zINSTREAM\0');
      const chunkSize = 64 * 1024;
      for (let offset = 0; offset < bytes.length; offset += chunkSize) {
        const chunk = bytes.subarray(offset, Math.min(offset + chunkSize, bytes.length));
        const lenBuf = Buffer.alloc(4);
        lenBuf.writeUInt32BE(chunk.length, 0);
        socket.write(lenBuf);
        socket.write(chunk);
      }
      // Zero-length chunk terminates INSTREAM
      socket.write(Buffer.alloc(4, 0));
    });

    socket.on('data', (chunk) => {
      reply += chunk.toString('utf8');
    });

    socket.on('end', () => {
      const clean = reply.replace(/\0/g, '').trim();
      if (/^stream:\s*OK$/i.test(clean)) {
        return finish(null, { status: 'clean', engine: 'clamav' });
      }
      const match = clean.match(/^stream:\s*(.+?)\s+FOUND$/i);
      if (match) {
        return finish(null, { status: 'quarantined', engine: 'clamav', signature: match[1] });
      }
      return finish(new Error(`Unexpected clamd response: ${clean || '<empty>'}`));
    });
  });
}

export function createScannerServer(options = {}) {
  const apiKey = (options.apiKey ?? API_KEY).trim();
  const clamdHost = options.clamdHost ?? CLAMD_HOST;
  const clamdPort = options.clamdPort ?? CLAMD_PORT;
  const timeoutMs = options.timeoutMs ?? CLAMD_TIMEOUT_MS;
  const maxBytes = options.maxBytes ?? MAX_BYTES;

  return http.createServer(async (req, res) => {
    if (req.method === 'GET' && req.url === '/health') {
      const ok = await pingClamd(clamdHost, clamdPort, 2000);
      return sendJson(res, ok ? 200 : 503, { ok, engine: 'clamav', clamd: ok ? 'PONG' : 'UNAVAILABLE' });
    }

    if (req.method !== 'POST' || req.url !== '/scan') {
      return sendJson(res, 404, { status: 'scan_failed', engine: 'clamav', error: 'Not found' });
    }

    if (!apiKey) {
      return sendJson(res, 503, { status: 'scan_failed', engine: 'clamav', error: 'Scanner API key not configured' });
    }

    const auth = req.headers.authorization ?? '';
    const expected = `Bearer ${apiKey}`;
    if (!constantTimeEquals(auth, expected)) {
      return sendJson(res, 401, { status: 'scan_failed', engine: 'clamav', error: 'Unauthorized' });
    }

    const contentType = String(req.headers['content-type'] ?? '').split(';')[0].trim().toLowerCase();
    if (contentType && !ALLOWED_MIMES.has(contentType)) {
      return sendJson(res, 415, { status: 'scan_failed', engine: 'clamav', error: `Unsupported media type: ${contentType}` });
    }

    const chunks = [];
    let total = 0;
    try {
      for await (const chunk of req) {
        total += chunk.length;
        if (total > maxBytes) {
          return sendJson(res, 413, { status: 'scan_failed', engine: 'clamav', error: 'Payload too large' });
        }
        chunks.push(chunk);
      }
      const bytes = Buffer.concat(chunks);
      if (bytes.length === 0) {
        return sendJson(res, 400, { status: 'scan_failed', engine: 'clamav', error: 'Empty payload' });
      }
      const result = await scanBufferWithClamd(bytes, clamdHost, clamdPort, timeoutMs);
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
    console.log(`PLAZ local ClamAV REST wrapper listening on http://${HOST}:${PORT} (fail-closed)`);
  });
}
