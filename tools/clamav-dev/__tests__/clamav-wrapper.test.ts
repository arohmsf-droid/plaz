import { describe, expect, it } from 'vitest';
import net from 'node:net';
import { createScannerServer } from '../server.mjs';
import { detectMagicMime } from '../../../supabase/functions/_shared/malware-scanner';

function startMockClamd(handler) {
  return new Promise((resolve) => {
    const srv = net.createServer(handler);
    srv.listen(0, '127.0.0.1', () => {
      const addr = srv.address();
      resolve({ server: srv, port: addr.port });
    });
  });
}

function listenHttp(server) {
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({ url: `http://127.0.0.1:${addr.port}`, close: () => new Promise((r) => server.close(r)) });
    });
  });
}

const EICAR = 'X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*';

describe('local ClamAV REST wrapper & fail-closed contract', () => {
  it('returns clean for benign PDF and quarantined for EICAR test signature', async () => {
    const clamd = await startMockClamd((socket) => {
      let buf = Buffer.alloc(0);
      socket.on('data', (chunk) => {
        buf = Buffer.concat([buf, chunk]);
        const text = buf.toString('latin1');
        if (text.includes('zPING\0')) {
          socket.end('PONG\0');
          return;
        }
        if (buf.length >= 14 && buf.subarray(buf.length - 4).equals(Buffer.alloc(4, 0))) {
          if (text.includes('EICAR-STANDARD-ANTIVIRUS-TEST-FILE')) {
            socket.end('stream: Win.Test.EICAR_HDB-1 FOUND\0');
          } else {
            socket.end('stream: OK\0');
          }
        }
      });
    });

    const httpSrv = createScannerServer({ apiKey: 'test-local-key', clamdPort: clamd.port, timeoutMs: 1000 });
    const { url, close } = await listenHttp(httpSrv);
    try {
      // Unauthenticated -> 401
      const unauth = await fetch(`${url}/scan`, { method: 'POST', body: '%PDF-1.4' });
      expect(unauth.status).toBe(401);

      // Clean PDF -> 200 clean
      const cleanRes = await fetch(`${url}/scan`, {
        method: 'POST',
        headers: { Authorization: 'Bearer test-local-key', 'Content-Type': 'application/pdf' },
        body: '%PDF-1.4 benign document',
      });
      expect(cleanRes.status).toBe(200);
      expect(await cleanRes.json()).toEqual({ status: 'clean', engine: 'clamav' });

      // EICAR -> 200 quarantined
      const eicarRes = await fetch(`${url}/scan`, {
        method: 'POST',
        headers: { Authorization: 'Bearer test-local-key', 'Content-Type': 'application/octet-stream' },
        body: EICAR,
      });
      expect(eicarRes.status).toBe(200);
      const eicarJson = await eicarRes.json();
      expect(eicarJson.status).toBe('quarantined');
      expect(eicarJson.signature).toContain('EICAR');

      // Empty payload -> 400
      const emptyRes = await fetch(`${url}/scan`, {
        method: 'POST',
        headers: { Authorization: 'Bearer test-local-key', 'Content-Type': 'application/pdf' },
        body: new Uint8Array(0),
      });
      expect(emptyRes.status).toBe(400);

      // Unsupported MIME -> 415
      const badMime = await fetch(`${url}/scan`, {
        method: 'POST',
        headers: { Authorization: 'Bearer test-local-key', 'Content-Type': 'text/html' },
        body: '<script>alert(1)</script>',
      });
      expect(badMime.status).toBe(415);

      // MIME spoofing check via existing detectMagicMime
      expect(detectMagicMime(new TextEncoder().encode('<script>bad</script>'))).toBeNull();
      expect(detectMagicMime(new TextEncoder().encode('%PDF-1.7'))).toBe('application/pdf');
    } finally {
      await close();
      clamd.server.close();
    }
  });

  it('fails closed (503 scan_failed) when clamd is unreachable or times out', async () => {
    // Unreachable port
    const downSrv = createScannerServer({ apiKey: 'test-local-key', clamdPort: 59991, timeoutMs: 300 });
    const down = await listenHttp(downSrv);
    try {
      const r = await fetch(`${down.url}/scan`, {
        method: 'POST',
        headers: { Authorization: 'Bearer test-local-key', 'Content-Type': 'application/pdf' },
        body: '%PDF-1.4 test',
      });
      expect(r.status).toBe(503);
      expect((await r.json()).status).toBe('scan_failed');
    } finally {
      await down.close();
    }

    // Hanging clamd -> timeout -> 503 scan_failed
    const hang = await startMockClamd(() => { /* intentionally never responds */ });
    const hangSrv = createScannerServer({ apiKey: 'test-local-key', clamdPort: hang.port, timeoutMs: 150 });
    const h = await listenHttp(hangSrv);
    try {
      const r = await fetch(`${h.url}/scan`, {
        method: 'POST',
        headers: { Authorization: 'Bearer test-local-key', 'Content-Type': 'application/pdf' },
        body: '%PDF-1.4 test',
      });
      expect(r.status).toBe(503);
      const j = await r.json();
      expect(j.status).toBe('scan_failed');
      expect(j.error).toMatch(/timeout/i);
    } finally {
      await h.close();
      hang.server.close();
    }
  });
});
