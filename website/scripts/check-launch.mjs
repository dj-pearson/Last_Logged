/** Lists what the owner still has to decide before the site can stand behind its own legal and support pages. */
import { owner } from '../src/config/owner.ts';

const missing = Object.entries(owner).filter(([, value]) => !value?.trim()).map(([name]) => name);
if (missing.length) {
  console.error(`Not ready to launch. Fill these in, in website/src/config/owner.ts:\n${missing.map((m) => `  - ${m}`).join('\n')}`);
  process.exit(1);
}
console.log('Every owner-supplied fact is filled in.');
