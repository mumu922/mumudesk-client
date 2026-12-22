const SECRET_KEYS = /password|token|secret|authorization|api[_-]?key|cookie|clipboard|proof/i;
const MAX_EVENTS = 600;
const MAX_TEXT = 2000;

function clean(value, depth = 0) {
  if (depth > 5) return '[truncated]';
  if (value == null || typeof value === 'number' || typeof value === 'boolean') return value;
  if (typeof value === 'string') return value.length > MAX_TEXT ? `${value.slice(0, MAX_TEXT)}…` : value;
  if (Array.isArray(value)) return value.slice(0, 40).map(item => clean(item, depth + 1));
  if (typeof value !== 'object') return String(value);
  const out = {};
  for (const [key, item] of Object.entries(value)) {
    if (SECRET_KEYS.test(key)) continue;
    out[key] = clean(item, depth + 1);
  }
  return out;
}

function now() { return new Date().toISOString(); }

export function createRemoteDiagnostics({
  deviceId = '', version = '', channel = 'stable', buildCommit = '',
  fetchImpl = globalThis.fetch?.bind(globalThis), token = '', source = 'web',
  maxEvents = MAX_EVENTS, onUploadError = () => {},
} = {}) {
  const startedAt = Date.now();
  const events = [];
  let uploaded = false;
  let uploadPromise = null;
  const record = (type, data = {}) => {
    const entry = { at: now(), type: String(type).slice(0, 80), data: clean(data) };
    events.push(entry);
    if (events.length > maxEvents) events.splice(0, events.length - maxEvents);
    return entry;
  };
  const snapshot = () => ({
    schema: 1,
    source,
    device_id: String(deviceId || '').slice(0, 128),
    version: String(version || '').slice(0, 64),
    channel: String(channel || 'stable').slice(0, 20),
    build_commit: String(buildCommit || '').slice(0, 64),
    started_at: new Date(startedAt).toISOString(),
    collected_at: now(),
    events: events.slice(),
  });
  const redactedBundle = () => clean(snapshot());
  const exportFile = (name = 'mumudesk-web-diagnostics.json') => {
    const payload = JSON.stringify(redactedBundle(), null, 2);
    if (typeof document === 'undefined' || typeof Blob === 'undefined' || typeof URL === 'undefined') return payload;
    const url = URL.createObjectURL(new Blob([payload], { type: 'application/json' }));
    const link = document.createElement('a');
    link.href = url; link.download = name; link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
    return payload;
  };
  const upload = async (path = '/api/feedback', note = '') => {
    if (uploaded) return { duplicate: true };
    if (typeof fetchImpl !== 'function') throw new Error('浏览器不支持反馈上传');
    const body = {
      device_id: String(deviceId || ''),
      product_version: String(version || ''),
      channel,
      summary: String(note || '').slice(0, MAX_TEXT),
      note: String(note || '').slice(0, MAX_TEXT),
      payload: redactedBundle(),
      source,
    };
    const headers = { Accept: 'application/json', 'Content-Type': 'application/json' };
    if (token) headers.Authorization = `Bearer ${token}`;
    try {
      const response = await fetchImpl(path, { method: 'POST', headers, body: JSON.stringify(body), mode: 'same-origin' });
      const text = await response.text();
      let data = {}; try { data = text ? JSON.parse(text) : {}; } catch (_) {}
      if (!response.ok) throw new Error(data.error || `反馈上传失败（HTTP ${response.status}）`);
      uploaded = true;
      return data;
    } catch (error) {
      onUploadError(error);
      throw error;
    }
  };
  const autoUploadFailure = (error) => {
    record('failure', { message: error?.message || String(error), stack: error?.stack || '' });
    if (!uploadPromise) uploadPromise = upload('/api/feedback', 'Web 远控失败自动诊断').catch(() => null);
    return uploadPromise;
  };
  return { record, snapshot, redactedBundle, exportFile, upload, autoUploadFailure };
}

export { clean as redactDiagnosticsValue };
