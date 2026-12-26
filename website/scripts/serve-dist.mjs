/**
 * Serves a build the way Cloudflare Pages does for this site: directory indexes,
 * .html without its extension, 404.html, _headers and 200 rewrites in _redirects.
 * `npx wrangler pages dev dist` runs the real thing.
 */
import { createReadStream, existsSync, readFileSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { extname, join, normalize } from 'node:path';
import { fileURLToPath } from 'node:url';

export const DIST = fileURLToPath(new URL('../dist', import.meta.url));

const types = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css',
  '.js': 'text/javascript',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.woff2': 'font/woff2',
  '.xml': 'application/xml',
  '.txt': 'text/plain',
  '.webmanifest': 'application/manifest+json',
};

const pattern = (path) =>
  new RegExp(`^${path.split('*').map((part) => part.replace(/[.+?^${}()|[\]\\]/g, '\\$&')).join('.*')}$`);

export function readHeaderRules(dir = DIST) {
  const rules = [];
  for (const line of readFileSync(join(dir, '_headers'), 'utf8').split('\n')) {
    if (line.trim() === '' || line.startsWith('#')) continue;
    if (!/^\s/.test(line)) rules.push({ path: pattern(line.trim()), drop: [], set: [] });
    else if (line.trim().startsWith('!')) rules.at(-1).drop.push(line.trim().slice(1).trim().toLowerCase());
    else {
      const [, name, value] = line.match(/^\s+([^:]+):\s*(.*)$/);
      rules.at(-1).set.push([name.toLowerCase(), value]);
    }
  }
  return rules;
}

export function headersFor(pathname, rules) {
  const headers = {};
  for (const rule of rules.filter((r) => r.path.test(pathname))) {
    for (const name of rule.drop) delete headers[name];
    for (const [name, value] of rule.set) headers[name] = headers[name] ? `${headers[name]}, ${value}` : value;
  }
  return headers;
}

export function rewrite(pathname, dir = DIST) {
  const rules = readFileSync(join(dir, '_redirects'), 'utf8').split('\n').filter((l) => l.trim() && !l.startsWith('#'));
  for (const [from, to, status] of rules.map((l) => l.trim().split(/\s+/))) {
    if (status === '200' && pattern(from).test(pathname)) return to;
  }
  return pathname;
}

export function resolveInDist(pathname, dir = DIST) {
  const path = join(dir, normalize(decodeURIComponent(rewrite(pathname, dir))));
  if (!path.startsWith(dir)) return null;
  return [path, join(path, 'index.html'), `${path}.html`].find((p) => existsSync(p) && statSync(p).isFile()) ?? null;
}

export async function serveDist(dir = DIST) {
  const rules = readHeaderRules(dir);
  const server = createServer((request, response) => {
    const { pathname } = new URL(request.url, 'http://localhost');
    const file = resolveInDist(pathname, dir);
    const target = file ?? join(dir, '404.html');
    response.writeHead(file ? 200 : 404, {
      'content-type': types[extname(target)] ?? 'application/octet-stream',
      ...headersFor(pathname, rules),
    });
    createReadStream(target).pipe(response);
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return { url: `http://127.0.0.1:${server.address().port}`, close: () => server.close() };
}
