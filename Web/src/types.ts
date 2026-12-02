export type BridgeStrategy = 'scheme' | 'jsbridge' | 'loopback';

export type ImageSourceScope = 'bundle' | 'sandbox-documents' | 'sandbox-caches';

export type LoopbackAuthMode = 'bearer' | 'query' | 'invalid';

export interface NativeBridgeConfig {
  scheme: string;
  jsBridgeHandler: string;
  webOrigin: string;
  loopbackBaseUrl: string;
  loopbackToken: string;
  iosVersion: string;
  initialImageId?: string;
}

export interface LocalImageItem {
  id: string;
  scope: ImageSourceScope;
  scopeDisplayName: string;
  relativePath: string;
  fileName: string;
  mimeType: string;
  byteSize: number;
  note: string;
}

export interface FetchOptions {
  triggerPreflight: boolean;
  loopbackAuthMode: LoopbackAuthMode;
}

export interface FetchDiagnosticResult {
  strategy: BridgeStrategy;
  strategyLabel: string;
  shortLabel: string;
  requestUrl: string;
  ok: boolean;
  statusCodeLabel: string;
  durationMs: number;
  blobSize: number;
  transferBytes: number;
  mimeType: string;
  objectUrl?: string;
  errorMessage?: string;
  flowSteps: string[];
  corsBadge: string;
  headers: Record<string, string>;
  extraMetrics: Record<string, string>;
}

declare global {
  interface Window {
    __NATIVE_BRIDGE_CONFIG__?: NativeBridgeConfig;
    __ON_NATIVE_SELECT_IMAGE__?: (item: LocalImageItem) => void;
    webkit?: {
      messageHandlers?: Record<
        string,
        {
          postMessage: (payload: Record<string, unknown>) => Promise<unknown>;
        }
      >;
    };
  }
}
