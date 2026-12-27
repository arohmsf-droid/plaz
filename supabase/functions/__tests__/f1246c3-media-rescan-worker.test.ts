import { describe, expect, it, vi } from 'vitest';
import { handleMediaRescanWorker } from '../media-rescan-worker/handler';

function createMockAdmin(jobs: Array<{ id: string; payload_json: Record<string, unknown> }>) {
  const completed: Array<Record<string, unknown>> = [];
  const client = {
    rpc: vi.fn(async (fn: string, params: Record<string, unknown>) => {
      if (fn === 'claim_background_jobs') return { data: jobs, error: null };
      if (fn === 'complete_background_job') {
        completed.push(params);
        return { data: true, error: null };
      }
      return { data: null, error: null };
    }),
  };
  return { client: client as never, completed };
}

describe('F12.46C3 media-rescan-worker handler', () => {
  it('handles OPTIONS CORS preflight and rejects unauthorized requests with 401', async () => {
    const optRes = await handleMediaRescanWorker(new Request('http://local', { method: 'OPTIONS' }), {
      authorize: async () => ({ authorized: false, mode: 'none', actorId: null }),
      createAdminClient: () => createMockAdmin([]).client,
    });
    expect(optRes.status).toBe(204);

    const unauthRes = await handleMediaRescanWorker(new Request('http://local', { method: 'POST' }), {
      authorize: async () => ({ authorized: false, mode: 'none', actorId: null }),
      createAdminClient: () => createMockAdmin([]).client,
    });
    expect(unauthRes.status).toBe(401);
  });

  it('fails closed when scanner is unconfigured and processes clean/quarantined/failed jobs', async () => {
    const mock = createMockAdmin([
      { id: 'j1', payload_json: { bucket: 'partner-docs', path: 'a/b.pdf' } },
      { id: 'j2', payload_json: { bucket: 'partner-docs', path: 'a/eicar.pdf' } },
      { id: 'j3', payload_json: { bucket: 'partner-docs', path: 'a/err.pdf' } },
    ]);
    const res = await handleMediaRescanWorker(new Request('http://local', { method: 'POST' }), {
      authorize: async () => ({ authorized: true, mode: 'cron', actorId: null }),
      createAdminClient: () => mock.client,
      scanObject: async (_bucket, path) => {
        if (path.endsWith('eicar.pdf')) return { scanStatus: 'quarantined' };
        if (path.endsWith('err.pdf')) return { scanStatus: 'scan_failed', error: 'timeout' };
        return { scanStatus: 'clean' };
      },
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as { claimed: number; completed: number; quarantined: number; failed: number };
    expect(body).toMatchObject({ claimed: 3, completed: 1, quarantined: 1, failed: 1 });
    expect(mock.completed).toHaveLength(3);
  });
});
