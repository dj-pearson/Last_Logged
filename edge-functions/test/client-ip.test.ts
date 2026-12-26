import { describe, it, expect, afterEach } from 'vitest';
import { Hono } from 'hono';
import { getClientIp, maskIp, rateLimitKey } from '../src/client-ip.js';

const app = new Hono();
app.get('/', (c) => c.text(getClientIp(c)));

async function ip(headers: Record<string, string>, socket?: string) {
  const env = socket ? { incoming: { socket: { remoteAddress: socket } } } : undefined;
  return (await app.request('/', { headers }, env)).text();
}

describe('getClientIp', () => {
  afterEach(() => {
    delete process.env.TRUSTED_PROXY_COUNT;
    delete process.env.TRUST_CF_CONNECTING_IP;
  });

  it('takes the entry our own proxy appended, not the one the caller typed', async () => {
    expect(await ip({ 'x-forwarded-for': '9.9.9.9, 203.0.113.7' })).toBe('203.0.113.7');
  });

  it('counts from the right when there are two proxies', async () => {
    process.env.TRUSTED_PROXY_COUNT = '2';
    expect(await ip({ 'x-forwarded-for': '9.9.9.9, 203.0.113.7, 172.16.0.1' })).toBe('203.0.113.7');
  });

  it('uses the socket when the header has fewer entries than proxies', async () => {
    process.env.TRUSTED_PROXY_COUNT = '2';
    expect(await ip({ 'x-forwarded-for': '9.9.9.9' }, '198.51.100.4')).toBe('198.51.100.4');
  });

  it('ignores the header entirely with no proxy in front', async () => {
    process.env.TRUSTED_PROXY_COUNT = '0';
    expect(await ip({ 'x-forwarded-for': '9.9.9.9' }, '::ffff:198.51.100.4')).toBe('198.51.100.4');
  });

  it('reads CF-Connecting-IP only when told to', async () => {
    const headers = { 'cf-connecting-ip': '203.0.113.9', 'x-forwarded-for': '172.16.0.1' };
    expect(await ip(headers)).toBe('172.16.0.1');
    process.env.TRUST_CF_CONNECTING_IP = 'true';
    expect(await ip(headers)).toBe('203.0.113.9');
  });

  it('ignores X-Real-IP and values that are not addresses', async () => {
    expect(await ip({ 'x-real-ip': '9.9.9.9' }, '198.51.100.4')).toBe('198.51.100.4');
    expect(await ip({ 'x-forwarded-for': '<script>' }, '198.51.100.4')).toBe('198.51.100.4');
    expect(await ip({})).toBe('unknown');
  });
});

describe('keys and logs', () => {
  it.each([
    ['203.0.113.7', '203.0.113.7', '203.0.113.0/24'],
    ['2001:db8:1:2:3:4:5:6', '2001:db8:1:2::/64', '2001:db8:1::/48'],
    ['2001:db8::1', '2001:db8:0:0::/64', '2001:db8:0::/48'],
    ['unknown', 'unknown', 'unknown'],
  ])('%s is counted as %s and logged as %s', (address, key, masked) => {
    expect(rateLimitKey(address)).toBe(key);
    expect(maskIp(address)).toBe(masked);
  });
});
