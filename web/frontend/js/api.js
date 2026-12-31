// Minimal API client + session state for the MuMuDesk console.

const TOKEN_KEY = 'mumudesk_console_token';

export class ApiError extends Error {
  constructor(status, message) {
    super(message);
    this.name = 'ApiError';
    this.status = status;
  }
}

export const session = {
  token: localStorage.getItem(TOKEN_KEY) || '',
  user: null,
  config: null,
};

let unauthorizedHandler = () => {};
export function onUnauthorized(handler) {
  unauthorizedHandler = handler;
}

export function setToken(token) {
  session.token = token || '';
  try {
    if (token) localStorage.setItem(TOKEN_KEY, token);
    else localStorage.removeItem(TOKEN_KEY);
  } catch (_) {
    /* storage may be unavailable in private mode; keep in-memory token */
  }
}

export function clearToken() {
  session.token = '';
  session.user = null;
  try {
    localStorage.removeItem(TOKEN_KEY);
  } catch (_) {
    /* ignore */
  }
}

export async function api(method, path, body, options = {}) {
  const { auth = true, timeout = 20000, skipUnauthorized = false } = options;
  const headers = { Accept: 'application/json' };
  if (options.ifMatch) headers['If-Match'] = options.ifMatch;
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (auth && session.token) headers.Authorization = `Bearer ${session.token}`;

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeout);
  let response;
  try {
    response = await fetch(path, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: controller.signal,
      cache: 'no-store',
    });
  } catch (err) {
    clearTimeout(timer);
    const aborted = err && err.name === 'AbortError';
    throw new ApiError(0, aborted ? '请求超时，请稍后重试' : '网络连接失败，请检查网络后重试');
  }
  clearTimeout(timer);

  const text = await response.text();
  let data = null;
  if (text) {
    try {
      data = JSON.parse(text);
    } catch (_) {
      data = text;
    }
  }

  if (response.status === 401 && auth && session.token) {
    clearToken();
    if (!skipUnauthorized) unauthorizedHandler();
  }
  if (!response.ok) {
    const message =
      data && typeof data === 'object' && typeof data.error === 'string'
        ? data.error
        : `请求失败（HTTP ${response.status}）`;
    throw new ApiError(response.status, message);
  }
  if (options.withStatus) return { status: response.status, data };
  if (options.withETag) return { data, etag: response.headers.get('ETag') };
  return data;
}
