import { http } from '@kit.NetworkKit';

// Some school servers return a JSON 404 for these public JS files. Retry the
// exact HTTPS resource without the browser's sticky session or any form data.
export function isWeihaiLoginAsset(url: string): boolean {
  return /^https:\/\/ids\.hit\.edu\.cn\/authserver\/cusWhnew\/static\/(?:common\/(?:jquery-latest\.min|utils)|js\/plugin\/toastr\.min|web\/js\/fido|custom\/js\/login-language-custom)\.js(?:\?v=[0-9.]{1,32})?$/.test(url);
}

export async function loadWeihaiAsset(url: string): Promise<ArrayBuffer | undefined> {
  if (!isWeihaiLoginAsset(url)) return undefined;
  for (let attempt = 0; attempt < 3; attempt++) {
    const request = http.createHttp();
    try {
      const response = await request.request(url, {
        method: http.RequestMethod.GET, maxRedirects: 0, usingCache: false,
        expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 2500, readTimeout: 3000
      });
      const headers = response.header as Record<string, string>;
      const mime = headers['content-type'] ?? headers['Content-Type'] ?? '';
      if (response.responseCode === 200 && /^(?:application|text)\/(?:x-)?javascript(?:;|$)/i.test(mime) &&
        response.result instanceof ArrayBuffer && response.result.byteLength > 0) return response.result;
      if (response.responseCode !== 404 && response.responseCode < 500) return undefined;
    } catch (_) {
      // Keep retries bounded and never follow redirects to a different source.
    } finally {
      request.destroy();
    }
  }
  return undefined;
}
