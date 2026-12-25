import { cryptoFramework } from '@kit.CryptoArchitectureKit';

const TOTP_PERIOD_MS: number = 30000;
const TOTP_MODULUS: number = 1000000;
const BASE32_MAX_CHARS: number = 6560;
const BASE32_MAX_BYTES: number = 4096;
const TOTP_INVALID_SECRET: string = 'TOTP 密钥无效';
const TOTP_INVALID_TIME: string = 'TOTP 时间无效';
const TOTP_GENERATION_FAILED: string = '动态验证码生成失败';

function base32Value(code: number): number {
  if (code >= 65 && code <= 90) return code - 65;
  if (code >= 97 && code <= 122) return code - 97;
  if (code >= 50 && code <= 55) return code - 24;
  return -1;
}

function base32Padding(remainder: number): number {
  switch (remainder) {
    case 0:
      return 0;
    case 2:
      return 6;
    case 4:
      return 4;
    case 5:
      return 3;
    case 7:
      return 1;
    default:
      return -1;
  }
}

function decodeBase32(secret: string): Uint8Array | undefined {
  if (typeof secret !== 'string' || secret.length === 0 || secret.length > BASE32_MAX_CHARS) {
    return undefined;
  }
  let dataLength: number = secret.length;
  while (dataLength > 0 && secret.charCodeAt(dataLength - 1) === 61) {
    dataLength--;
  }
  const padding: number = secret.length - dataLength;
  if (padding > 6 || (padding > 0 && secret.length % 8 !== 0)) return undefined;
  const expectedPadding: number = base32Padding(dataLength % 8);
  if (expectedPadding < 0 || (padding > 0 && padding !== expectedPadding)) return undefined;

  const byteLength: number = Math.floor((dataLength * 5) / 8);
  if (byteLength < 1 || byteLength > BASE32_MAX_BYTES) return undefined;
  const bytes: Uint8Array = new Uint8Array(byteLength);
  let accumulator: number = 0;
  let bits: number = 0;
  let byteIndex: number = 0;
  for (let i = 0; i < dataLength; i++) {
    const value: number = base32Value(secret.charCodeAt(i));
    if (value < 0) return undefined;
    accumulator = (accumulator << 5) | value;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes[byteIndex] = (accumulator >>> bits) & 0xff;
      byteIndex++;
      accumulator &= bits > 0 ? (1 << bits) - 1 : 0;
    }
  }
  // RFC 4648 encodings have zero-valued unused bits before padding.
  if (bits > 0 && accumulator !== 0) return undefined;
  if (byteIndex !== byteLength) return undefined;
  return bytes;
}

export function isValidTotpSecret(secret: string): boolean {
  return decodeBase32(secret) !== undefined;
}

export async function generateTotp(secret: string, nowMs: number): Promise<string> {
  const keyBytes: Uint8Array | undefined = decodeBase32(secret);
  if (!keyBytes) throw new Error(TOTP_INVALID_SECRET);
  if (typeof nowMs !== 'number' || !Number.isFinite(nowMs) || nowMs < 0) {
    throw new Error(TOTP_INVALID_TIME);
  }
  const counter: number = Math.floor(nowMs / TOTP_PERIOD_MS);
  if (!Number.isSafeInteger(counter) || counter < 0) throw new Error(TOTP_INVALID_TIME);

  const message: Uint8Array = new Uint8Array(8);
  let remaining: number = counter;
  for (let i = 7; i >= 0; i--) {
    message[i] = remaining % 256;
    remaining = Math.floor(remaining / 256);
  }

  let digest: Uint8Array;
  try {
    const keyGenerator = cryptoFramework.createSymKeyGenerator('HMAC');
    const keyBlob: cryptoFramework.DataBlob = { data: keyBytes };
    const key = await keyGenerator.convertKey(keyBlob);
    const spec: cryptoFramework.HmacSpec = { algName: 'HMAC', mdName: 'SHA1' };
    const mac = cryptoFramework.createMac(spec);
    await mac.init(key);
    const messageBlob: cryptoFramework.DataBlob = { data: message };
    await mac.update(messageBlob);
    const output = await mac.doFinal();
    digest = output.data;
  } catch (_) {
    throw new Error(TOTP_GENERATION_FAILED);
  }

  if (!digest || digest.length < 4) throw new Error(TOTP_GENERATION_FAILED);
  const offset: number = digest[digest.length - 1] & 0x0f;
  if (offset + 4 > digest.length) throw new Error(TOTP_GENERATION_FAILED);
  const binary: number = ((digest[offset] & 0x7f) << 24) |
    ((digest[offset + 1] & 0xff) << 16) |
    ((digest[offset + 2] & 0xff) << 8) |
    (digest[offset + 3] & 0xff);
  return String(binary % TOTP_MODULUS).padStart(6, '0');
}
