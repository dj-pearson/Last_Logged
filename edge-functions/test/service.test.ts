import { describe, it, expect, beforeAll, afterAll, afterEach } from 'vitest';
import { spawn, ChildProcess } from 'node:child_process';
import { generateKeyPairSync } from 'node:crypto';
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

// Runs the real process (src/index.ts) against a stand-in for Supabase. Signals,
// draining, exit codes and streamed bodies cannot be seen from app.fetch.
const ROOT = fileURLToPath(new URL('..', import.meta.url));
const KEY = generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' });

let supabase: http.Server;
let rpcDelayMs = 0;
let onRpc = () => {};
let child: ChildProcess;
let output = '';

beforeAll(async () => {
  supabase = http.createServer((req, res) => {
    const reply = (body: unknown) => res.setHeader('Content-Type', 'application/json').end(JSON.stringify(body));
    if (req.url?.includes('/rpc/apply_billing_event')) {
      onRpc();
      setTimeout(() => reply({ outcome: 'applied', tier: 'premium' }), rpcDelayMs);
    } else reply([]);
  });
  await once(supabase.listen(0, '127.0.0.1'), 'listening');
});
afterAll(() => void supabase.close());
afterEach(() => void child?.kill('SIGKILL'));

async function start(options: { nodeArgs?: string[]; env?: Record<string, string> } = {}) {
  output = '';
  // Port 0 would hide the real port, so reserve one and give it back.
  const probe = http.createServer().listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const { port } = probe.address() as AddressInfo;
  probe.close();

  child = spawn(process.execPath, ['--import', 'tsx', ...(options.nodeArgs ?? []), 'src/index.ts'], {
    cwd: ROOT,
    env: {
      PATH: process.env.PATH,
      PORT: String(port),
      SUPABASE_URL: `http://127.0.0.1:${(supabase.address() as AddressInfo).port}`,
      SUPABASE_SERVICE_ROLE_KEY: 'service-role',
      REVENUECAT_WEBHOOK_AUTH: 'webhook-value',
      APNS_KEY_ID: 'KEY1234567',
      APNS_TEAM_ID: 'TEAM123456',
      APNS_KEY_CONTENT: Buffer.from(KEY).toString('base64'),
      APNS_PRODUCTION: 'false',
      RATE_LIMIT_STORE: 'memory',
      ...options.env,
    },
  });
  child.stdout!.on('data', (d) => (output += d));
  child.stderr!.on('data', (d) => (output += d));
  return `http://127.0.0.1:${port}`;
}

async function until(condition: () => boolean, what: string) {
  for (let i = 0; i < 400; i++) {
    if (condition()) return;
    await new Promise((resolve) => setTimeout(resolve, 25));
  }
  throw new Error(`Timed out waiting for ${what}. Output:\n${output}`);
}
const started = () => until(() => output.includes('server_started'), 'the server');
const exit = async () => (child.exitCode !== null ? child.exitCode : ((await once(child, 'exit'))[0] as number));

const EVENT = JSON.stringify({
  event: {
    id: 'evt-1', type: 'INITIAL_PURCHASE', event_timestamp_ms: 1658726378679, product_id: 'premium_monthly',
    expiration_at_ms: 1661404774000, environment: 'PRODUCTION', entitlement_ids: ['premium'],
    original_transaction_id: 'txn', app_user_id: '4bedb450-8ef2-41e9-b475-0800200c9a66', aliases: [],
  },
});

describe('the running service', { timeout: 30_000 }, () => {
  it('answers a request in flight before it exits on SIGTERM', async () => {
    rpcDelayMs = 1_000;
    const received = new Promise<void>((resolve) => (onRpc = resolve));
    const url = await start();
    await started();
    const delivery = fetch(`${url}/webhooks/revenuecat`, {
      method: 'POST', headers: { Authorization: 'webhook-value' }, body: EVENT,
    });
    await received;

    child.kill('SIGTERM');
    await until(() => output.includes('shutdown_start'), 'shutdown to start');
    await expect(fetch(`${url}/health/live`)).rejects.toThrow();

    const res = await delivery;
    expect(res.status).toBe(200);
    await expect(res.json()).resolves.toMatchObject({ outcome: 'applied' });
    const answered = Date.now();
    expect(await exit()).toBe(0);
    // Not held open by the client's idle keep-alive connection.
    expect(Date.now() - answered).toBeLessThan(2_000);
    expect(output).toContain('shutdown_complete');
  });

  it('gives up on a request that outlasts the deadline', async () => {
    rpcDelayMs = 20_000;
    const received = new Promise<void>((resolve) => (onRpc = resolve));
    const url = await start();
    await started();
    const delivery = fetch(`${url}/webhooks/revenuecat`, {
      method: 'POST', headers: { Authorization: 'webhook-value' }, body: EVENT,
    }).catch(() => 'cut off');
    await received;
    const sent = Date.now();
    child.kill('SIGTERM');
    expect(await exit()).toBe(1);
    expect(Date.now() - sent).toBeLessThan(9_500);
    expect(await delivery).toBe('cut off');
  });

  it('logs an uncaught exception and exits non-zero', async () => {
    const crash = 'data:text/javascript,setTimeout(()=>{throw new Error("boom")},2500)';
    await start({ nodeArgs: ['--import', crash] });
    expect(await exit()).toBe(1);
    expect(output).toContain('"error":"boom"');
    expect(output).toContain('uncaughtException');
  });

  it('refuses a 3 MB chunked body with 413', async () => {
    const url = new URL(await start());
    await started();
    const status = await new Promise<number>((resolve, reject) => {
      const req = http.request(
        { host: url.hostname, port: url.port, path: '/webhooks/revenuecat', method: 'POST', headers: { Authorization: 'webhook-value' } },
        (res) => (res.resume(), resolve(res.statusCode!))
      );
      // The server may close before everything is written.
      req.on('error', (err: NodeJS.ErrnoException) => (err.code === 'EPIPE' || err.code === 'ECONNRESET' ? undefined : reject(err)));
      for (let i = 0; i < 48; i++) req.write(Buffer.alloc(65_536, 'x'));
      req.end();
    });
    expect(status).toBe(413);
    expect((await fetch(new URL('/health', url))).status).toBe(200);
  });

  it('refuses to start with a key that is not a key', async () => {
    await start({ env: { APNS_KEY_CONTENT: Buffer.from('nonsense').toString('base64'), APNS_PRODUCTION: '' } });
    expect(await exit()).toBe(1);
    expect(output).toContain('APNS_KEY_CONTENT');
    expect(output).toContain('APNS_PRODUCTION');
    expect(output).not.toContain('server_started');
  });
});
