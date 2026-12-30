import type { APIRoute } from 'astro';
import {
  ANDROID_PACKAGE,
  androidCertFingerprint,
  warnIfMissing,
} from '../../config/app-association';

export const prerender = true;

/** Served at `/.well-known/assetlinks.json` for Android App Links verification. */
export const GET: APIRoute = () => {
  warnIfMissing();

  // An empty list is valid and claims nothing, which is right until the app is in Play.
  const body = androidCertFingerprint === null ? [] : [
    {
      relation: ['delegate_permission/common.handle_all_urls'],
      target: {
        namespace: 'android_app',
        package_name: ANDROID_PACKAGE,
        sha256_cert_fingerprints: [androidCertFingerprint],
      },
    },
  ];

  return new Response(JSON.stringify(body, null, 2), {
    headers: { 'Content-Type': 'application/json' },
  });
};
