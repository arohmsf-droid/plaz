import http from 'node:http';
import net from 'node:net';
import crypto from 'node:crypto';

const PORT = Number(process.env.PORT || 8080);
const CLAMD_HOST = process.env.CLAMD_HOST || '127.0.0.1';
const CLAMD_PORT = Number(process.env.CLAMD_PORT || 3310);
const API_KEY = process.env.MALWARE_SCANNER_API_KEY || '';
const MAX_BYTES = 16 * 1024 * 1024;
const TIMEOUT_MS = 10000;

function timingSafeMatch(a, b) {
  if (!a || !b || a.length !== b.length) return false;
  return crypto.timingSafeEqual(Buffer.from(a), Buffer.from(b));
}

function sendClamdPing() {
  return new Promise((resolve, reject) => {
    const sock = net.createConnection({ host: CLAMD_HOST, port: CLAMD_PORT });
    let data = '';
    sock.setTimeout(3000);
    sock.on('connect', () => sock.write('zPING\0'));
    sock.on('data', (chunk) => { data += chunk.toString(); });
    sock.on('end', () => resolve(data.trim().replace(/\0/g, '')));
    sock.on('timeout', () => { sock.destroy(); reject(new Error('clamd ping timeout')); });
    sock.on('error', reject);
  });
}

function scanWithClamd(buffer) {
  return new Promise((resolve, reject) => {
    const sock = net.createConnection({ host: CLAMD_HOST, port: CLAMD_PORT });
    let resp = '';
    sock.setTimeout(TIMEOUT_MS);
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
      sock.write(Buffer.alloc(4));
    });
    sock.on('data', (chunk) => { resp += chunk.toString(); });
    sock.on('end', () => {
      const cleaned = resp.trim().replace(/\0/g, '');
      if (cleaned.includes('OK')) {
        resolve({ status: 'clean', engine: 'clamav', raw: cleaned });
      } else if (cleaned.includes('FOUND')) {
        resolve({ status: 'quarantined', engine: 'clamav', signature: cleaned });
      } else {
        resolve({ status: 'scan_failed', engine: 'clamav', raw: cleaned });
      }
    });
    sock.on('timeout', () => { sock.destroy(); reject(new Error('clamd scan timeout')); });
    sock.on('error', reject);
  });
}

http.createServer(async (req, res) => {
  res.setHeader('Content-Type', 'application/json');

  if (req.method === 'GET' && req.url === '/health') {
    try {
      const pong = await sendClamdPing();
      res.writeHead(pong === 'PONG' ? 200 : 503);
      res.end(JSON.stringify({ ok: pong === 'PONG', clamd: pong }));
    } catch (err) {
      res.writeHead(503);
      res.end(JSON.stringify({ ok: false, error: err.message }));
    }
    return;
  }

  if (req.method === 'POST' && req.url === '/scan') {
    const auth = req.headers.authorization || '';
    const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
    if (!API_KEY || !timingSafeMatch(token, API_KEY)) {
      res.writeHead(401);
      res.end(JSON.stringify({ error: 'Unauthorized' }));
      return;
    }

    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > MAX_BYTES) {
        res.writeHead(413);
        res.end(JSON.stringify({ status: 'quarantined', error: 'Payload exceeds 16 MB' }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', async () => {
      try {
        const result = await scanWithClamd(Buffer.concat(chunks));
        res.writeHead(200);
        res.end(JSON.stringify(result));
      } catch (err) {
        res.writeHead(503);
        res.end(JSON.stringify({ status: 'scan_failed', engine: 'clamav', error: err.message }));
      }
    });
    return;
  }

  res.writeHead(404);
  res.end(JSON.stringify({ error: 'Not Found' }));
}).listen(PORT, () => console.log(`PLAZ ClamAV scanner listening on :${PORT}`));
