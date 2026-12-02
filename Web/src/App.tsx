import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  fetchLocalImage,
  formatBytes,
  listLocalImages,
  loadRuntimeConfig,
  testPathTraversalAttack,
} from './bridges/fetchStrategies';
import { SchemePlayground } from './components/SchemePlayground';
import type {
  BridgeStrategy,
  FetchDiagnosticResult,
  FetchOptions,
  LocalImageItem,
  LoopbackAuthMode,
  NativeBridgeConfig,
} from './types';

type MainTab = 'compare' | 'scheme-lab' | 'cors-lab';

const STRATEGY_ORDER: BridgeStrategy[] = ['scheme', 'jsbridge', 'loopback'];

const STRATEGY_META: Record<BridgeStrategy, { title: string; tag: string; summary: string }> = {
  scheme: {
    title: 'SchemeHandler',
    tag: '推荐 · 零膨胀',
    summary: '自定义 app-local:// 协议，Native 直接吐二进制 + CORS 响应头，支持 OPTIONS 预检。',
  },
  jsbridge: {
    title: 'JSBridge',
    tag: '免 CORS · +33%',
    summary: '通过 WKScriptMessageHandlerWithReply 回传 Base64 DataURL，无跨源限制但有编码膨胀。',
  },
  loopback: {
    title: 'Loopback HTTP',
    tag: '跨端口 · Token',
    summary: 'NWListener 监听 127.0.0.1 独立端口，走标准 HTTP + 一次性 Token 鉴权 + CORS 预检。',
  },
};

export const App: React.FC = () => {
  const [config, setConfig] = useState<NativeBridgeConfig | null>(null);
  const [selectedItem, setSelectedItem] = useState<LocalImageItem | null>(null);
  const [mainTab, setMainTab] = useState<MainTab>('compare');
  const [viewMode, setViewMode] = useState<'compare' | 'single'>('compare');
  const [activeStrategy, setActiveStrategy] = useState<BridgeStrategy>('scheme');
  const [options, setOptions] = useState<FetchOptions>({
    triggerPreflight: true,
    loopbackAuthMode: 'bearer',
  });
  const [results, setResults] = useState<Partial<Record<BridgeStrategy, FetchDiagnosticResult>>>({});
  const [loading, setLoading] = useState(false);
  const [lastRunInfo, setLastRunInfo] = useState<{ count: number; time: string } | null>(null);
  const [traversalLog, setTraversalLog] = useState<string | null>(null);
  const [initError, setInitError] = useState<string | null>(null);

  const activeUrlsRef = useRef<string[]>([]);
  const configRef = useRef<NativeBridgeConfig | null>(null);
  const optionsRef = useRef<FetchOptions>(options);
  optionsRef.current = options;

  const revokeOldObjectUrls = useCallback(() => {
    for (const u of activeUrlsRef.current) {
      URL.revokeObjectURL(u);
    }
    activeUrlsRef.current = [];
  }, []);

  useEffect(() => {
    return () => revokeOldObjectUrls();
  }, [revokeOldObjectUrls]);

  const runAllStrategies = useCallback(
    async (item: LocalImageItem, cfg: NativeBridgeConfig, opts: FetchOptions) => {
      setLoading(true);
      revokeOldObjectUrls();

      const entries = await Promise.all(
        STRATEGY_ORDER.map(async (s) => {
          const r = await fetchLocalImage(s, item, cfg, opts);
          return [s, r] as const;
        }),
      );

      const nextMap: Partial<Record<BridgeStrategy, FetchDiagnosticResult>> = {};
      for (const [s, r] of entries) {
        if (r.objectUrl) {
          activeUrlsRef.current.push(r.objectUrl);
        }
        nextMap[s] = r;
      }

      setResults(nextMap);
      setLastRunInfo((prev) => ({
        count: (prev?.count ?? 0) + 1,
        time: new Date().toLocaleTimeString('zh-CN', { hour12: false }),
      }));
      setLoading(false);
    },
    [revokeOldObjectUrls],
  );

  // 供 Native SwiftUI 点击缩略图或新写沙盒图时主动推送选中项给 H5
  useEffect(() => {
    window.__ON_NATIVE_SELECT_IMAGE__ = (item: LocalImageItem) => {
      setSelectedItem(item);
      setTraversalLog(null);
      if (configRef.current) {
        void runAllStrategies(item, configRef.current, optionsRef.current);
      }
    };
    return () => {
      delete window.__ON_NATIVE_SELECT_IMAGE__;
    };
  }, [runAllStrategies]);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const cfg = await loadRuntimeConfig();
        configRef.current = cfg;
        const list = await listLocalImages(cfg);
        if (cancelled) return;
        setConfig(cfg);

        const initial = list.find((x) => x.id === cfg.initialImageId) ?? list[0] ?? null;
        if (initial) {
          setSelectedItem(initial);
          await runAllStrategies(initial, cfg, optionsRef.current);
        }
      } catch (err) {
        if (!cancelled) {
          setInitError(err instanceof Error ? err.message : String(err));
        }
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [runAllStrategies]);

  const maxDurationMs = useMemo(() => {
    const values = STRATEGY_ORDER.map((s) => results[s]?.durationMs ?? 0);
    return Math.max(...values, 1);
  }, [results]);

  const handleUpdateOptions = (patch: Partial<FetchOptions>) => {
    const next = { ...options, ...patch };
    setOptions(next);
    if (config && selectedItem) {
      void runAllStrategies(selectedItem, config, next);
    }
  };

  const handleTestTraversal = async () => {
    if (!config) return;
    const res = await testPathTraversalAttack('scheme', config);
    setTraversalLog(`越权拦截验证：GET ${res.url} → HTTP ${res.status} (${res.message})`);
  };

  if (initError) {
    return (
      <main className="page">
        <div className="error-banner">
          <h3>无法连接 Native Bridge</h3>
          <p>{initError}</p>
        </div>
      </main>
    );
  }

  const focusedResult = results[activeStrategy];

  return (
    <main className="page">
      {/* H5 顶层主导航（三大板块单行紧凑展示） */}
      <nav className="main-tabs">
        <button
          type="button"
          className={mainTab === 'compare' ? 'active' : ''}
          onClick={() => setMainTab('compare')}
        >
          三方案对比
        </button>
        <button
          type="button"
          className={mainTab === 'scheme-lab' ? 'active' : ''}
          onClick={() => setMainTab('scheme-lab')}
        >
          Scheme 能力
        </button>
        <button
          type="button"
          className={mainTab === 'cors-lab' ? 'active' : ''}
          onClick={() => setMainTab('cors-lab')}
        >
          CORS &amp; 抓包
        </button>
      </nav>

      {/* Tab 1：三方案对比 / 单方案详情 */}
      {mainTab === 'compare' && (
        <>
          <section className="mode-bar">
            <div className="mode-title">
              <span className="selected-file">{selectedItem?.fileName ?? '等待 Native 选图...'}</span>
              {selectedItem && (
                <span className="selected-sub">
                  {selectedItem.scopeDisplayName} · {selectedItem.mimeType} · {formatBytes(selectedItem.byteSize)}
                </span>
              )}
            </div>
            <div className="segmented small">
              <button
                type="button"
                className={viewMode === 'compare' ? 'active' : ''}
                onClick={() => setViewMode('compare')}
              >
                同屏对比
              </button>
              <button
                type="button"
                className={viewMode === 'single' ? 'active' : ''}
                onClick={() => setViewMode('single')}
              >
                单方案
              </button>
            </div>
          </section>

          {viewMode === 'compare' ? (
            <section className="compare-list">
              {STRATEGY_ORDER.map((s) => {
                const r = results[s];
                const meta = STRATEGY_META[s];
                const widthPct = r ? Math.max(12, Math.round((r.durationMs / maxDurationMs) * 100)) : 0;
                const overheadPct =
                  r && r.blobSize > 0 && r.transferBytes > r.blobSize
                    ? Math.round(((r.transferBytes - r.blobSize) / r.blobSize) * 100)
                    : 0;

                return (
                  <article
                    key={s}
                    className={`compare-card ${r && !r.ok ? 'card-fail' : ''}`}
                    onClick={() => {
                      setActiveStrategy(s);
                      setViewMode('single');
                    }}
                  >
                    <div className="compare-thumb checkerboard">
                      {loading || !r ? (
                        <span className="mini-hint">...</span>
                      ) : r.ok && r.objectUrl ? (
                        <img src={r.objectUrl} alt={meta.title} className="compare-img" />
                      ) : (
                        <span className="mini-err">{r.statusCodeLabel}</span>
                      )}
                    </div>

                    <div className="compare-body">
                      <div className="compare-head">
                        <span className="compare-title">{meta.title}</span>
                        <span className={`status-pill ${r?.ok ? 'ok' : 'err'}`}>
                          {r ? `${r.statusCodeLabel} · ${r.durationMs}ms` : '等待中'}
                        </span>
                      </div>

                      <div className="bar-track">
                        <div className={`bar-fill bar-${s}`} style={{ width: `${widthPct}%` }} />
                      </div>

                      <div className="compare-metrics">
                        <span className="metric-chip">{r?.corsBadge ?? meta.tag}</span>
                        <span className="metric-chip">
                          传输 {r ? formatBytes(r.transferBytes) : '-'}
                          {overheadPct > 0 ? ` (+${overheadPct}%)` : ''}
                        </span>
                      </div>

                      {r && !r.ok && r.errorMessage && (
                        <div className="inline-err">{r.errorMessage}</div>
                      )}
                    </div>
                  </article>
                );
              })}
            </section>
          ) : (
            <section className="single-card">
              <div className="strategy-tabs">
                {STRATEGY_ORDER.map((s) => {
                  const r = results[s];
                  return (
                    <button
                      key={s}
                      type="button"
                      className={`tab-btn ${activeStrategy === s ? 'active' : ''}`}
                      onClick={() => setActiveStrategy(s)}
                    >
                      <span className={`dot ${r?.ok ? 'dot-ok' : 'dot-err'}`} />
                      <span>{STRATEGY_META[s].title}</span>
                      {r && <span className="tab-ms">{r.durationMs}ms</span>}
                    </button>
                  );
                })}
              </div>

              <p className="strategy-summary">{STRATEGY_META[activeStrategy].summary}</p>

              <div className="stage checkerboard">
                {loading || !focusedResult ? (
                  <div className="stage-msg">Fetching...</div>
                ) : focusedResult.ok && focusedResult.objectUrl ? (
                  <>
                    <img src={focusedResult.objectUrl} alt={selectedItem?.fileName} className="stage-img" />
                    <span className="stage-badge top-left">
                      {focusedResult.mimeType} · {formatBytes(focusedResult.blobSize)}
                    </span>
                    <span className="stage-badge top-right">
                      {focusedResult.statusCodeLabel} · {focusedResult.durationMs}ms
                    </span>
                  </>
                ) : (
                  <div className="stage-msg err-text">
                    <strong>{focusedResult.statusCodeLabel}</strong>
                    <div>{focusedResult.errorMessage}</div>
                  </div>
                )}
              </div>

              {focusedResult && (
                <div className="flow-strip">
                  {focusedResult.flowSteps.map((step, idx) => (
                    <React.Fragment key={step}>
                      <span className="flow-node">{step}</span>
                      {idx < focusedResult.flowSteps.length - 1 && <span className="flow-arrow">→</span>}
                    </React.Fragment>
                  ))}
                </div>
              )}
            </section>
          )}
        </>
      )}

      {/* Tab 2：WKURLSchemeHandler 6 大进阶能力箱 */}
      {mainTab === 'scheme-lab' && config && (
        <SchemePlayground config={config} selectedItem={selectedItem} />
      )}

      {/* Tab 3：CORS & 安全实验与抓包头 */}
      {mainTab === 'cors-lab' && (
        <section className="lab-card">
          <div className="lab-header">
            <div>
              <span className="lab-title">CORS &amp; 鉴权实验</span>
              {lastRunInfo && (
                <span className="run-stamp">
                  第 {lastRunInfo.count} 次 · {lastRunInfo.time}
                </span>
              )}
            </div>
            <button
              type="button"
              className="mini-btn"
              disabled={loading || !config || !selectedItem}
              onClick={() => config && selectedItem && void runAllStrategies(selectedItem, config, options)}
            >
              {loading ? '测试中...' : '重新测试'}
            </button>
          </div>

          <div className="cors-summary-strip">
            {STRATEGY_ORDER.map((s) => {
              const r = results[s];
              return (
                <button
                  key={s}
                  type="button"
                  className={`cors-chip ${activeStrategy === s ? 'selected' : ''} ${r?.ok ? 'ok' : 'err'}`}
                  onClick={() => setActiveStrategy(s)}
                >
                  <span>{STRATEGY_META[s].title}</span>
                  <strong>{r ? `${r.statusCodeLabel} · ${r.durationMs}ms` : '...'}</strong>
                </button>
              );
            })}
          </div>

          <label className="lab-row">
            <div>
              <div className="lab-label">触发 OPTIONS Preflight</div>
              <div className="lab-desc">附带 X-Demo-Request-Id 自定义请求头</div>
            </div>
            <input
              type="checkbox"
              checked={options.triggerPreflight}
              onChange={(e) => handleUpdateOptions({ triggerPreflight: e.target.checked })}
            />
          </label>

          <div className="lab-row">
            <div>
              <div className="lab-label">Loopback Token 鉴权</div>
              <div className="lab-desc">切到「错 Token」切回对比页可见 401 拦截</div>
            </div>
            <div className="segmented small">
              {(['bearer', 'query', 'invalid'] as LoopbackAuthMode[]).map((mode) => (
                <button
                  key={mode}
                  type="button"
                  className={options.loopbackAuthMode === mode ? 'active' : ''}
                  onClick={() => handleUpdateOptions({ loopbackAuthMode: mode })}
                >
                  {mode === 'bearer' ? 'Bearer' : mode === 'query' ? 'Query' : '错 Token'}
                </button>
              ))}
            </div>
          </div>

          <button type="button" className="ghost-btn" onClick={() => void handleTestTraversal()}>
            测试 ../ 路径穿越拦截 (HTTP 403)
          </button>

          {traversalLog && <div className="traversal-banner">{traversalLog}</div>}

          <div className="inspector">
            <div className="insp-line">
              <span>H5 Origin:</span> <code>{window.location.origin}</code>
            </div>
            <div className="insp-line">
              <span>Scheme / API:</span>{' '}
              <code>{config ? `${config.scheme}:// · ${config.loopbackBaseUrl}` : '-'}</code>
            </div>
            {focusedResult && (
              <>
                <div className="insp-line">
                  <span>URL ({focusedResult.shortLabel}):</span> <code>{focusedResult.requestUrl}</code>
                </div>
                {Object.entries(focusedResult.headers).map(([k, v]) => (
                  <div key={k} className="insp-line">
                    <span>{k}:</span> <code>{v}</code>
                  </div>
                ))}
              </>
            )}
          </div>
        </section>
      )}
    </main>
  );
};
