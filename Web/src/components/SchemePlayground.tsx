import React, { useEffect, useRef, useState } from 'react';
import { formatBytes } from '../bridges/fetchStrategies';
import type { LocalImageItem, NativeBridgeConfig } from '../types';

interface Props {
  config: NativeBridgeConfig;
  selectedItem: LocalImageItem | null;
}

export const SchemePlayground: React.FC<Props> = ({ config, selectedItem }) => {
  // 1. ImageIO 下采样缩略图
  const [thumbWidth, setThumbWidth] = useState<number>(240);
  const [thumbStats, setThumbStats] = useState<{
    url: string;
    objectUrl: string;
    size: number;
    originalSize: number;
    transform: string;
    ms: number;
  } | null>(null);
  const thumbUrlRef = useRef<string | null>(null);

  // 2. CoreImage 实时二维码
  const [qrText, setQrText] = useState('https://github.com/sunimp/WKLocalImageDemo');

  // 3. Range 206 音频分片
  const [rangeResult, setRangeResult] = useState<string | null>(null);

  // 4. 离线 JSON API (GET / POST)
  const [apiOutput, setApiOutput] = useState<string | null>(null);

  // 5. ETag / 304 条件缓存
  const [cachedETag, setCachedETag] = useState<string | null>(null);
  const [etagLog, setEtagLog] = useState<string | null>(null);

  // 6. AbortController + webView(_:stop:) 取消保护
  const [streamStatus, setStreamStatus] = useState<string>('待测试');
  const abortRef = useRef<AbortController | null>(null);

  useEffect(() => {
    return () => {
      if (thumbUrlRef.current) URL.revokeObjectURL(thumbUrlRef.current);
      abortRef.current?.abort();
    };
  }, []);

  // 自动刷新选中图片的缩略图对比
  useEffect(() => {
    if (!selectedItem) return;
    let cancelled = false;
    (async () => {
      const qs = thumbWidth > 0 ? `?w=${thumbWidth}&q=80` : '';
      const url = `${config.scheme}://${selectedItem.scope}/${encodeURIComponent(selectedItem.relativePath)}${qs}`;
      const start = performance.now();
      const res = await fetch(url, { mode: 'cors' });
      if (!res.ok || cancelled) return;
      const blob = await res.blob();
      if (cancelled) return;
      if (thumbUrlRef.current) URL.revokeObjectURL(thumbUrlRef.current);
      const objectUrl = URL.createObjectURL(blob);
      thumbUrlRef.current = objectUrl;
      const origSize = Number(res.headers.get('x-original-size') || selectedItem.byteSize);
      setThumbStats({
        url,
        objectUrl,
        size: blob.size,
        originalSize: origSize,
        transform: res.headers.get('x-image-transform') || 'original',
        ms: Math.round((performance.now() - start) * 100) / 100,
      });
    })();
    return () => {
      cancelled = true;
    };
  }, [config.scheme, selectedItem, thumbWidth]);

  const handleTestRange = async () => {
    const url = `${config.scheme}://media/demo-chord.wav`;
    const res = await fetch(url, {
      mode: 'cors',
      headers: { Range: 'bytes=0-4095' },
    });
    const buf = await res.arrayBuffer();
    const contentRange = res.headers.get('content-range') || '-';
    setRangeResult(`HTTP ${res.status} · 收到 ${buf.byteLength} B · Content-Range: ${contentRange}`);
  };

  const handleGetDeviceAPI = async () => {
    const res = await fetch(`${config.scheme}://api/device-info`, { mode: 'cors' });
    const json = await res.json();
    setApiOutput(`GET /api/device-info (${res.status})\n${JSON.stringify(json, null, 2)}`);
  };

  const handlePostEchoAPI = async () => {
    const payload = {
      from: 'React H5',
      selectedFile: selectedItem?.fileName ?? 'none',
      sentAt: new Date().toISOString(),
    };
    const res = await fetch(`${config.scheme}://api/echo`, {
      method: 'POST',
      mode: 'cors',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
    const json = await res.json();
    setApiOutput(`POST /api/echo (${res.status})\n${JSON.stringify(json, null, 2)}`);
  };

  const handleTestETag = async () => {
    if (!selectedItem) return;
    const url = `${config.scheme}://${selectedItem.scope}/${encodeURIComponent(selectedItem.relativePath)}`;
    const headers: Record<string, string> = {};
    if (cachedETag) {
      headers['If-None-Match'] = cachedETag;
    }
    const start = performance.now();
    const res = await fetch(url, { mode: 'cors', headers });
    const ms = Math.round((performance.now() - start) * 100) / 100;
    const newETag = res.headers.get('etag');
    if (newETag) setCachedETag(newETag);

    if (res.status === 304) {
      setEtagLog(`HTTP 304 Not Modified · 0 B 传输 · ${ms}ms · 命中 ETag ${newETag}`);
    } else {
      const blob = await res.blob();
      setEtagLog(`HTTP ${res.status} · 传输 ${formatBytes(blob.size)} · ${ms}ms · ETag=${newETag}（再点一次测 304）`);
    }
  };

  const handleStartSlowStream = async () => {
    if (!selectedItem) return;
    abortRef.current?.abort();
    const controller = new AbortController();
    abortRef.current = controller;
    setStreamStatus('分块流式拉取中（1.6s）... 可随时点「Abort 取消」');

    const url = `${config.scheme}://stream/slow/${selectedItem.scope}/${encodeURIComponent(selectedItem.relativePath)}?chunks=8&intervalMs=200`;
    const start = performance.now();
    try {
      const res = await fetch(url, { mode: 'cors', signal: controller.signal });
      const blob = await res.blob();
      const ms = Math.round(performance.now() - start);
      setStreamStatus(`流式完成：HTTP ${res.status} · ${formatBytes(blob.size)} · ${ms}ms`);
    } catch (err) {
      const ms = Math.round(performance.now() - start);
      if (err instanceof DOMException && err.name === 'AbortError') {
        setStreamStatus(`已安全 Abort（${ms}ms）：Native webView(_:stop:) 已清理任务，零崩溃 ✓`);
      } else {
        setStreamStatus(`异常: ${String(err)}`);
      }
    }
  };

  const qrUrl = `${config.scheme}://generate/qr?text=${encodeURIComponent(qrText)}&size=220`;
  const audioUrl = `${config.scheme}://media/demo-chord.wav`;
  const savedPct =
    thumbStats && thumbStats.originalSize > 0
      ? Math.max(0, Math.round((1 - thumbStats.size / thumbStats.originalSize) * 100))
      : 0;

  return (
    <div className="play-grid">
      {/* 1. ImageIO 动态下采样 */}
      <section className="play-card">
        <div className="play-head">
          <span className="play-title">① ImageIO 按需缩略图（省内存）</span>
          <div className="segmented small">
            {[160, 320, 0].map((w) => (
              <button
                key={w}
                type="button"
                className={thumbWidth === w ? 'active' : ''}
                onClick={() => setThumbWidth(w)}
              >
                {w === 0 ? '原图' : `${w}px`}
              </button>
            ))}
          </div>
        </div>
        {thumbStats && (
          <div className="thumb-compare-row">
            <div className="play-thumb checkerboard">
              <img src={thumbStats.objectUrl} alt="downsample" />
            </div>
            <div className="play-meta">
              <div>
                <strong>{formatBytes(thumbStats.size)}</strong>{' '}
                <span className="muted">/ 原图 {formatBytes(thumbStats.originalSize)}</span>
              </div>
              <div className="metric-row">
                <span className="metric-chip">{thumbStats.transform}</span>
                {savedPct > 0 && <span className="status-pill ok">省 {savedPct}%</span>}
                <span className="metric-chip">{thumbStats.ms}ms</span>
              </div>
            </div>
          </div>
        )}
      </section>

      {/* 2. CoreImage 实时二维码 */}
      <section className="play-card">
        <div className="play-head">
          <span className="play-title">② CoreImage 实时生成二维码 PNG</span>
          <span className="metric-chip">generate/qr</span>
        </div>
        <div className="qr-row">
          <img src={qrUrl} alt="QR Code" className="qr-img" />
          <div className="qr-controls">
            <input
              type="text"
              className="text-input"
              value={qrText}
              onChange={(e) => setQrText(e.target.value)}
              placeholder="输入任意文本即时生成..."
            />
            <div className="muted-sm">
              直接由 Native <code>CIQRCodeGenerator</code> 渲染 PNG 经 <code>app-local://</code> 返回
            </div>
          </div>
        </div>
      </section>

      {/* 3. Range 206 流式音视频 */}
      <section className="play-card">
        <div className="play-head">
          <span className="play-title">③ Range 206 分片流式媒体</span>
          <button type="button" className="mini-btn" onClick={() => void handleTestRange()}>
            测 Range 206
          </button>
        </div>
        <audio controls src={audioUrl} className="audio-player" />
        {rangeResult && <div className="code-log">{rangeResult}</div>}
      </section>

      {/* 4. 离线 JSON API (GET / POST) */}
      <section className="play-card">
        <div className="play-head">
          <span className="play-title">④ 本地离线 API（GET / POST Body）</span>
          <div className="btn-pair">
            <button type="button" className="mini-btn" onClick={() => void handleGetDeviceAPI()}>
              GET
            </button>
            <button type="button" className="mini-btn" onClick={() => void handlePostEchoAPI()}>
              POST
            </button>
          </div>
        </div>
        {apiOutput ? (
          <pre className="json-pre">{apiOutput}</pre>
        ) : (
          <div className="muted-sm">点击 GET 读设备状态，或 POST 实测读取 request.httpBody</div>
        )}
      </section>

      {/* 5. ETag / 304 条件缓存 */}
      <section className="play-card">
        <div className="play-head">
          <span className="play-title">⑤ ETag / 304 Not Modified 缓存</span>
          <div className="btn-pair">
            <button type="button" className="mini-btn" onClick={() => void handleTestETag()}>
              {cachedETag ? '带 ETag 再请求' : '首次请求'}
            </button>
            {cachedETag && (
              <button
                type="button"
                className="mini-btn subtle"
                onClick={() => {
                  setCachedETag(null);
                  setEtagLog(null);
                }}
              >
                清 ETag
              </button>
            )}
          </div>
        </div>
        <div className="code-log">
          {etagLog ?? '先点「首次请求」拿 ETag，再点一次带 If-None-Match 命中 304'}
        </div>
      </section>

      {/* 6. 慢速分块流 + AbortController */}
      <section className="play-card">
        <div className="play-head">
          <span className="play-title">⑥ 分块流式 + stop: 取消防崩溃</span>
          <div className="btn-pair">
            <button type="button" className="mini-btn" onClick={() => void handleStartSlowStream()}>
              发起慢请求
            </button>
            <button
              type="button"
              className="mini-btn danger"
              onClick={() => abortRef.current?.abort()}
            >
              Abort 取消
            </button>
          </div>
        </div>
        <div className="code-log">{streamStatus}</div>
      </section>
    </div>
  );
};
