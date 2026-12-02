import type {
  BridgeStrategy,
  FetchDiagnosticResult,
  FetchOptions,
  LocalImageItem,
  NativeBridgeConfig,
} from '../types';

const DEFAULT_HANDLER = 'localImageBridge';

export function getBridgeHandler(config?: NativeBridgeConfig) {
  const name = config?.jsBridgeHandler || DEFAULT_HANDLER;
  const handler = window.webkit?.messageHandlers?.[name];
  if (!handler) {
    throw new Error(`未检测到 WKWebView JSBridge (${name})，请在 iOS App 内运行`);
  }
  return handler;
}

export async function loadRuntimeConfig(): Promise<NativeBridgeConfig> {
  if (window.__NATIVE_BRIDGE_CONFIG__) {
    return window.__NATIVE_BRIDGE_CONFIG__;
  }
  const handler = getBridgeHandler();
  return (await handler.postMessage({ action: 'getRuntimeConfig' })) as NativeBridgeConfig;
}

export async function listLocalImages(config: NativeBridgeConfig): Promise<LocalImageItem[]> {
  const handler = getBridgeHandler(config);
  const reply = (await handler.postMessage({ action: 'listImages' })) as { items: LocalImageItem[] };
  return reply.items || [];
}

export async function createDynamicSandboxImage(
  config: NativeBridgeConfig,
  label: string,
): Promise<LocalImageItem> {
  const handler = getBridgeHandler(config);
  return (await handler.postMessage({
    action: 'createSandboxImage',
    scope: 'sandbox-documents',
    label,
  })) as LocalImageItem;
}

export function buildThumbnailUrl(item: LocalImageItem, config: NativeBridgeConfig): string {
  return `${config.scheme}://${item.scope}/${encodeURIComponent(item.relativePath)}`;
}

/**
 * 方案 1：WKURLSchemeHandler 自定义 Scheme（app-local://<scope>/<relativePath>）
 */
async function fetchViaSchemeHandler(
  item: LocalImageItem,
  config: NativeBridgeConfig,
  options: FetchOptions,
): Promise<FetchDiagnosticResult> {
  const url = `${config.scheme}://${item.scope}/${encodeURIComponent(item.relativePath)}`;
  const start = performance.now();
  const requestHeaders: Record<string, string> = {};
  if (options.triggerPreflight) {
    requestHeaders['X-Demo-Request-Id'] = `scheme-${Date.now()}`;
  }

  const flowSteps = options.triggerPreflight
    ? ['H5 fetch()', 'OPTIONS 204', `${config.scheme}:// GET`, 'Blob 直出']
    : ['H5 fetch()', `${config.scheme}:// GET`, 'CORS 放行', 'Blob 直出'];

  try {
    const response = await fetch(url, {
      method: 'GET',
      mode: 'cors',
      headers: requestHeaders,
    });
    const headers = collectExposedHeaders(response);

    if (!response.ok) {
      const errText = await response.text();
      return {
        strategy: 'scheme',
        strategyLabel: '方案 1 · WKURLSchemeHandler',
        shortLabel: 'SchemeHandler',
        requestUrl: url,
        ok: false,
        statusCodeLabel: `HTTP ${response.status}`,
        durationMs: roundMs(performance.now() - start),
        blobSize: 0,
        transferBytes: 0,
        mimeType: response.headers.get('content-type') || 'unknown',
        errorMessage: extractErrorMessage(errText, response.status),
        flowSteps,
        corsBadge: options.triggerPreflight ? 'Preflight' : 'CORS',
        headers,
        extraMetrics: {
          编码膨胀: '0%（二进制直出）',
        },
      };
    }

    const blob = await response.blob();
    const objectUrl = URL.createObjectURL(blob);
    return {
      strategy: 'scheme',
      strategyLabel: '方案 1 · WKURLSchemeHandler',
      shortLabel: 'SchemeHandler',
      requestUrl: url,
      ok: true,
      statusCodeLabel: `HTTP ${response.status}`,
      durationMs: roundMs(performance.now() - start),
      blobSize: blob.size,
      transferBytes: blob.size,
      mimeType: blob.type || response.headers.get('content-type') || item.mimeType,
      objectUrl,
      flowSteps,
      corsBadge: options.triggerPreflight ? 'CORS + OPTIONS ✓' : 'CORS ✓',
      headers,
      extraMetrics: {
        传输方式: '二进制直出（0% 膨胀）',
      },
    };
  } catch (error) {
    return {
      strategy: 'scheme',
      strategyLabel: '方案 1 · WKURLSchemeHandler',
      shortLabel: 'SchemeHandler',
      requestUrl: url,
      ok: false,
      statusCodeLabel: 'BLOCKED',
      durationMs: roundMs(performance.now() - start),
      blobSize: 0,
      transferBytes: 0,
      mimeType: 'unknown',
      errorMessage: error instanceof Error ? error.message : String(error),
      flowSteps,
      corsBadge: 'CORS 失败',
      headers: {},
      extraMetrics: {},
    };
  }
}

/**
 * 方案 2：WKScriptMessageHandlerWithReply（JSBridge 回 Data URL，再 fetch(dataUrl) 转 Blob）
 */
async function fetchViaJSBridge(
  item: LocalImageItem,
  config: NativeBridgeConfig,
): Promise<FetchDiagnosticResult> {
  const virtualUrl = `webkit.messageHandlers.${config.jsBridgeHandler}.postMessage({ scope: "${item.scope}", path: "${item.relativePath}" })`;
  const start = performance.now();
  const flowSteps = ['postMessage()', 'Native 读文件', 'Base64 DataURL', 'fetch(data:) → Blob'];

  try {
    const handler = getBridgeHandler(config);
    const reply = (await handler.postMessage({
      action: 'fetchImage',
      scope: item.scope,
      relativePath: item.relativePath,
    })) as {
      mimeType: string;
      byteSize: number;
      base64Length: number;
      overheadPercent: number;
      nativeDurationMs: number;
      dataUrl: string;
    };

    const blob = await fetch(reply.dataUrl).then((r) => r.blob());
    const objectUrl = URL.createObjectURL(blob);

    return {
      strategy: 'jsbridge',
      strategyLabel: '方案 2 · JSBridge (WithReply)',
      shortLabel: 'JSBridge',
      requestUrl: virtualUrl,
      ok: true,
      statusCodeLabel: 'IPC OK',
      durationMs: roundMs(performance.now() - start),
      blobSize: blob.size,
      transferBytes: reply.base64Length,
      mimeType: blob.type || reply.mimeType,
      objectUrl,
      flowSteps,
      corsBadge: 'IPC 免 CORS',
      headers: {
        'X-Bridge-Channel': config.jsBridgeHandler,
        'Content-Type': reply.mimeType,
      },
      extraMetrics: {
        Native耗时: `${reply.nativeDurationMs} ms`,
        Base64传输: `${formatBytes(reply.base64Length)} (+${reply.overheadPercent}%)`,
      },
    };
  } catch (error) {
    return {
      strategy: 'jsbridge',
      strategyLabel: '方案 2 · JSBridge (WithReply)',
      shortLabel: 'JSBridge',
      requestUrl: virtualUrl,
      ok: false,
      statusCodeLabel: 'IPC ERR',
      durationMs: roundMs(performance.now() - start),
      blobSize: 0,
      transferBytes: 0,
      mimeType: 'unknown',
      errorMessage: error instanceof Error ? error.message : String(error),
      flowSteps,
      corsBadge: 'IPC 异常',
      headers: {},
      extraMetrics: {},
    };
  }
}

/**
 * 方案 3：本机 Loopback HTTP Server（独立端口，真实跨源 + Token 鉴权 + CORS Preflight）
 */
async function fetchViaLoopbackHTTP(
  item: LocalImageItem,
  config: NativeBridgeConfig,
  options: FetchOptions,
): Promise<FetchDiagnosticResult> {
  const basePath = `${config.loopbackBaseUrl}/images/${item.scope}/${encodeURIComponent(item.relativePath)}`;
  const tokenToSend = options.loopbackAuthMode === 'invalid' ? 'wrong-token-demo' : config.loopbackToken;
  const useQueryAuth = options.loopbackAuthMode === 'query';
  const url = useQueryAuth
    ? `${basePath}?token=${encodeURIComponent(tokenToSend)}`
    : basePath;

  const requestHeaders: Record<string, string> = {};
  if (!useQueryAuth) {
    requestHeaders['Authorization'] = `Bearer ${tokenToSend}`;
  }
  if (options.triggerPreflight) {
    requestHeaders['X-Demo-Request-Id'] = `loopback-${Date.now()}`;
  }

  const willPreflight = !useQueryAuth || options.triggerPreflight;
  const flowSteps = willPreflight
    ? ['H5 fetch()', 'OPTIONS 204', '127.0.0.1 Token 校验', 'HTTP 200 Blob']
    : ['H5 fetch()', '127.0.0.1 Query 校验', 'CORS 放行', 'HTTP 200 Blob'];

  const start = performance.now();

  try {
    const response = await fetch(url, {
      method: 'GET',
      mode: 'cors',
      headers: requestHeaders,
    });
    const headers = collectExposedHeaders(response);

    if (!response.ok) {
      const errText = await response.text();
      return {
        strategy: 'loopback',
        strategyLabel: '方案 3 · Loopback HTTP',
        shortLabel: 'Loopback HTTP',
        requestUrl: url,
        ok: false,
        statusCodeLabel: `HTTP ${response.status}`,
        durationMs: roundMs(performance.now() - start),
        blobSize: 0,
        transferBytes: 0,
        mimeType: response.headers.get('content-type') || 'unknown',
        errorMessage: extractErrorMessage(errText, response.status),
        flowSteps,
        corsBadge: response.status === 401 ? 'Token 拒绝 (401)' : `HTTP ${response.status}`,
        headers,
        extraMetrics: {
          鉴权模式: options.loopbackAuthMode,
        },
      };
    }

    const blob = await response.blob();
    const objectUrl = URL.createObjectURL(blob);
    return {
      strategy: 'loopback',
      strategyLabel: '方案 3 · Loopback HTTP',
      shortLabel: 'Loopback HTTP',
      requestUrl: url,
      ok: true,
      statusCodeLabel: `HTTP ${response.status}`,
      durationMs: roundMs(performance.now() - start),
      blobSize: blob.size,
      transferBytes: blob.size,
      mimeType: blob.type || response.headers.get('content-type') || item.mimeType,
      objectUrl,
      flowSteps,
      corsBadge: willPreflight ? '跨端口 + OPTIONS ✓' : '跨端口 CORS ✓',
      headers,
      extraMetrics: {
        鉴权方式: useQueryAuth ? 'Query Token' : 'Authorization Bearer',
      },
    };
  } catch (error) {
    return {
      strategy: 'loopback',
      strategyLabel: '方案 3 · Loopback HTTP',
      shortLabel: 'Loopback HTTP',
      requestUrl: url,
      ok: false,
      statusCodeLabel: 'NET ERR',
      durationMs: roundMs(performance.now() - start),
      blobSize: 0,
      transferBytes: 0,
      mimeType: 'unknown',
      errorMessage: error instanceof Error ? error.message : String(error),
      flowSteps,
      corsBadge: '网络异常',
      headers: {},
      extraMetrics: {},
    };
  }
}

export async function fetchLocalImage(
  strategy: BridgeStrategy,
  item: LocalImageItem,
  config: NativeBridgeConfig,
  options: FetchOptions,
): Promise<FetchDiagnosticResult> {
  switch (strategy) {
    case 'scheme':
      return fetchViaSchemeHandler(item, config, options);
    case 'jsbridge':
      return fetchViaJSBridge(item, config);
    case 'loopback':
      return fetchViaLoopbackHTTP(item, config, options);
  }
}

export async function testPathTraversalAttack(
  strategy: 'scheme' | 'loopback',
  config: NativeBridgeConfig,
): Promise<{ status: number; message: string; url: string }> {
  const url =
    strategy === 'scheme'
      ? `${config.scheme}://sandbox-documents/%2e%2e/secret.plist`
      : `${config.loopbackBaseUrl}/images/sandbox-documents/%2e%2e/secret.plist?token=${encodeURIComponent(config.loopbackToken)}`;
  const res = await fetch(url, { mode: 'cors' });
  const text = await res.text();
  return {
    status: res.status,
    message: extractErrorMessage(text, res.status),
    url,
  };
}

function extractErrorMessage(raw: string, status: number): string {
  try {
    const parsed = JSON.parse(raw) as { error?: string };
    if (parsed.error) return parsed.error;
  } catch {
    // ignore
  }
  return raw || `HTTP ${status}`;
}

function collectExposedHeaders(response: Response): Record<string, string> {
  const keys = [
    'content-type',
    'content-length',
    'access-control-allow-origin',
    'x-bridge-strategy',
    'x-image-scope',
    'x-resolved-file',
    'x-cors-echo-origin',
    'x-auth-mode',
  ];
  const result: Record<string, string> = {};
  for (const key of keys) {
    const val = response.headers.get(key);
    if (val !== null) {
      result[key] = val;
    }
  }
  return result;
}

function roundMs(ms: number): number {
  return Math.round(ms * 100) / 100;
}

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}
