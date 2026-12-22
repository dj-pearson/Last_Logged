// @ts-check
import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';

// Pages that carry noindex. scripts/check-dist.mjs fails the build if a noindex
// page ever reaches the sitemap.
const unlisted = /^\/(404|coming-soon|auth|open|tracker|share)(\/|$)/;

// https://astro.build/config
export default defineConfig({
  site: 'https://lastlogged.com',
  output: 'static',
  trailingSlash: 'always',
  build: { inlineStylesheets: 'never' },
  // Keep scripts in files rather than inline, so the CSP can stay strict.
  vite: { build: { assetsInlineLimit: 0 } },
  integrations: [sitemap({ filter: (page) => !unlisted.test(new URL(page).pathname) })],
});
