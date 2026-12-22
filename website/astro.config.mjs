// @ts-check
import { readFileSync, writeFileSync } from 'node:fs';
import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';
import { authServer } from './src/config/auth-server.ts';

// Pages that carry noindex. scripts/check-dist.mjs fails the build if a noindex
// page ever reaches the sitemap.
const unlisted = /^\/(404|coming-soon|auth|open|tracker|share)(\/|$)/;

/** The auth pages may talk to the auth server and nothing else may. */
const authOrigin = {
  name: 'auth-origin-in-headers',
  hooks: {
    /** @param {{ dir: URL }} options */
    'astro:build:done': ({ dir }) => {
      const file = new URL('_headers', dir);
      const origin = authServer ? new URL(authServer.url).origin : "'none'";
      writeFileSync(file, readFileSync(file, 'utf8').replace(/connect-src __SUPABASE_ORIGIN__/, `connect-src ${origin}`));
    },
  },
};

// https://astro.build/config
export default defineConfig({
  site: 'https://lastlogged.com',
  output: 'static',
  trailingSlash: 'always',
  // Astro 7's default drops the space where a line of text ends before a tag.
  compressHTML: true,
  build: { inlineStylesheets: 'never' },
  // Keep scripts in files rather than inline, so the CSP can stay strict.
  vite: { build: { assetsInlineLimit: 0 } },
  integrations: [sitemap({ filter: (page) => !unlisted.test(new URL(page).pathname) }), authOrigin],
});
