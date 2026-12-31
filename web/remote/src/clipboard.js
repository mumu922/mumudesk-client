/* Browser clipboard adapter for the existing message.proto Clipboard union. */

const TEXT_FORMAT = 0;
const IMAGE_RGBA_FORMAT = 21;
const MAX_TEXT = 8 * 1024 * 1024;
const MAX_IMAGE = 64 * 1024 * 1024;

function bytes(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  if (Array.isArray(value)) return Uint8Array.from(value);
  return null;
}

function clipboardMessage({ content, format, width = 0, height = 0 }) {
  return { union: { $case: 'clipboard', clipboard: {
    compress: false, content, format, width, height,
  } } };
}

function clipboardItems(message) {
  const union = message?.union;
  const items = (union?.multi_clipboards ?? message?.multi_clipboards)?.clipboards;
  if (Array.isArray(items)) return items;
  const item = union?.clipboard ?? message?.clipboard;
  return item ? [item] : [];
}

function clipboardOf(message) {
  const items = clipboardItems(message);
  return items.find((item) => Number(item?.format ?? 0) === TEXT_FORMAT)
    ?? items.find((item) => Number(item?.format) === IMAGE_RGBA_FORMAT) ?? items[0] ?? null;
}

export function createClipboard({ send, notice = () => {}, onText = () => {}, onImage = () => {}, decompress } = {}) {
  if (typeof send !== 'function') throw new TypeError('send is required');
  const encode = new TextEncoder();
  const decode = new TextDecoder('utf-8', { fatal: true });
  let closed = false;

  const sendText = (text) => {
    if (closed) throw new Error('clipboard is closed');
    if (typeof text !== 'string') throw new TypeError('clipboard text must be a string');
    const content = encode.encode(text);
    if (content.length > MAX_TEXT) throw new Error('剪贴板文本超过 8 MiB');
    send(clipboardMessage({ content, format: TEXT_FORMAT }));
  };

  const readTextAndSend = async () => {
    if (closed) throw new Error('clipboard is closed');
    if (!globalThis.navigator?.clipboard?.readText) throw new Error('浏览器不允许读取剪贴板');
    const text = await globalThis.navigator.clipboard.readText();
    sendText(text);
    return text;
  };

  const receive = (message) => {
    if (closed) return null;
    const items = clipboardItems(message);
    if (!items.length) return null;
    let result = null;
    for (const clipboard of items) {
      const format = Number(clipboard.format ?? TEXT_FORMAT);
      if (format !== TEXT_FORMAT && format !== IMAGE_RGBA_FORMAT) {
        notice('暂不支持远端剪贴板格式 ' + format);
        if (!result) result = { format: 'unsupported' };
        continue;
      }
      const limit = format === TEXT_FORMAT ? MAX_TEXT : MAX_IMAGE;
      let content = bytes(clipboard.content ?? new Uint8Array());
      if (!content || content.length > limit) throw new Error('远端剪贴板内容格式错误或过大');
      if (clipboard.compress) {
        if (typeof decompress !== 'function') throw new Error('无法解压远端剪贴板，请检查 zstd 支持');
        content = bytes(decompress(content, limit));
        if (!content || content.length > limit) throw new Error('远端剪贴板解压失败或过大');
      }
      if (format === TEXT_FORMAT) {
        let text;
        try { text = decode.decode(content); }
        catch (_) { throw new Error('远端剪贴板 UTF-8 无效'); }
        onText(text);
        result = { format: 'text', text };
        continue;
      }
      const width = Number(clipboard.width);
      const height = Number(clipboard.height);
      if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width <= 0 || height <= 0 || content.length !== width * height * 4) {
        throw new Error('远端图片剪贴板尺寸无效');
      }
      const image = { content: content.slice(), width, height };
      onImage(image);
      if (!result) result = { format: 'image-rgba', ...image };
    }
    return result;
  };

  const sendImage = ({ data, width, height } = {}) => {
    if (closed) throw new Error('clipboard is closed');
    const content = bytes(data);
    if (!content || content.length > MAX_IMAGE || !Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width <= 0 || height <= 0 || content.length !== width * height * 4) {
      throw new Error('图片剪贴板需要有效的 RGBA ImageData');
    }
    send(clipboardMessage({ content, format: IMAGE_RGBA_FORMAT, width, height }));
  };

  return {
    sendText,
    readTextAndSend,
    sendImage,
    receive,
    close() { closed = true; },
  };
}

export { clipboardOf, clipboardMessage, IMAGE_RGBA_FORMAT, TEXT_FORMAT };
