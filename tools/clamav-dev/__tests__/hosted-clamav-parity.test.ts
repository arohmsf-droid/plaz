import net from 'node:net';
import http from 'node:http';
import { afterEach, describe, expect, it } from 'vitest';
// @ts-expect-error ESM wrapper module without .d.ts
import { createScannerServer } from '../../../services/clamav-scanner/server.mjs';

const TEST_KEY = 'f122-test-scanner-key-0123456789';
const servers: Array<net.Server | http.Server> = [];

afterEach(async () => {
  await Promise.all(
    servers.splice(0).map(
      (srv) => new Promise<void>((resolve) => srv.close(() => resolve())),
    ),
  );
});

async function startMockClamd(reply: string) {
  const clamd = net.createServer((socket) => {
    socket.on('data', (buf) => {
      const text = buf.toString('utf8');
      if (text.includes('zPING')) {
        socket.end('PONG\0');
      } else if (buf.length >= 4 && buf.subarray(buf.length - 4).every((b) => b === 0)) {
        socket.end(`${reply}\0`);
      }
    });
  });
  await new Promise<void>((r) => clamd.listen(0, '127.0.0.1', r));
  servers.push(clamd);
  return (clamd.address() as net.AddressInfo).port;
}

async function startWrapper(clamdPort: number, maxBytes = 1024) {
  const srv = createScannerServer({ apiKey: TEST_KEY, clamdHost: '127.0.0.1', clamdPort, maxBytes, timeoutMs: 1000 });
  await new Promise<void>((r) => srv.listen(0, '127.0.0.1', r));
  servers.push(srv);
  return `http://127.0.0.1:${(srv.address() as net.AddressInfo).port}`;
}

describe('F12.2 hosted ClamAV wrapper parity (services/clamav-scanner/server.mjs)', () => {
  it('returns clean for strict OK and quarantined for strict FOUND', async () => {
    const okPort = await startMockClamd('stream: OK');
    const okUrl = await startWrapper(okPort);
    const res1 = await fetch(`${okUrl}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'application/pdf' },
      body: Buffer.from('%PDF-1.4 clean'),
    });
    expect(res1.status).toBe(200);
    expect(await res1.json()).toEqual({ status: 'clean', engine: 'clamav' });

    const virusPort = await startMockClamd('stream: Eicar-Test-Signature FOUND');
    const virusUrl = await startWrapper(virusPort);
    const res2 = await fetch(`${virusUrl}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'application/pdf' },
      body: Buffer.from('EICAR'),
    });
    expect(res2.status).toBe(200);
    expect(await res2.json()).toEqual({
      status: 'quarantined',
      engine: 'clamav',
      signature: 'Eicar-Test-Signature',
    });
  });

  it('rejects malformed clamd response (no substring false-clean), bad auth, empty, MIME, oversized, and unavailable', async () => {
    const spoofPort = await startMockClamd('NOT OK RANDOM GARBAGE');
    const url = await startWrapper(spoofPort, 64);

    const malformed = await fetch(`${url}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'application/pdf' },
      body: Buffer.from('%PDF-1.4'),
    });
    expect(malformed.status).toBe(503);
    expect((await malformed.json()).status).toBe('scan_failed');

    const unauth = await fetch(`${url}/scan`, {
      method: 'POST',
      headers: { Authorization: 'Bearer wrong', 'Content-Type': 'application/pdf' },
      body: Buffer.from('%PDF-1.4'),
    });
    expect(unauth.status).toBe(401);

    const empty = await fetch(`${url}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'application/pdf' },
      body: Buffer.alloc(0),
    });
    expect(empty.status).toBe(400);

    const badMime = await fetch(`${url}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'text/html' },
      body: Buffer.from('<html></html>'),
    });
    expect(badMime.status).toBe(415);

    const big = await fetch(`${url}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'application/pdf' },
      body: Buffer.alloc(128, 0x41),
    });
    expect(big.status).toBe(413);
    expect((await big.json()).status).toBe('scan_failed');

    const downUrl = await startWrapper(1);
    const down = await fetch(`${downUrl}/scan`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${TEST_KEY}`, 'Content-Type': 'application/pdf' },
      body: Buffer.from('%PDF-1.4'),
    });
    expect(down.status).toBe(503);
    expect((await down.json()).status).toBe('scan_failed');
  });
});
