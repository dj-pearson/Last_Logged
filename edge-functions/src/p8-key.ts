import crypto from "node:crypto";

/**
 * Reads an Apple .p8 key given as base64 of the file or as the PEM text itself.
 * Throws unless it is a usable EC private key.
 */
export function readP8Key(content: string): string {
  const pem = content.includes("BEGIN")
    ? content.replace(/\\n/g, "\n")
    : Buffer.from(content, "base64").toString("utf8");
  const { asymmetricKeyType } = crypto.createPrivateKey(pem);
  if (asymmetricKeyType !== "ec") throw new Error(`expected an EC key, got ${asymmetricKeyType}`);
  return pem;
}
