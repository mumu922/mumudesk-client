/* Browser clipboard adapter for the existing message.proto Clipboard union. */

const TEXT_FORMAT = 0;
const IMAGE_RGBA_FORMAT = 21;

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

function clipboardOf(message) {
  const union = message?.union;
  if (union?.$case === 'clipboard') return union.clipboard;
  if (message?.clipboard) return message.clipboard;
  return null;
}

export function createClipboard({ send, notice = () => {}, onText = () => {}, onImage = () => {} } = {}) {
  if (typeof send !== 'function') throw new TypeError('send is required');
  const encode = new TextEncoder();
  const decode = new TextDecoder();
  let closed = false;

  const sendText = (text) => {
    if (closed) throw new Error('clipboard is closed');
    if (typeof text !== 'string') throw new TypeError('clipboard text must be a string');
    send(clipboardMessage({ content: encode.encode(text), format: TEXT_FORMAT }));
  };

  const readTextAndSend = async () => {
    if (!globalThis.navigator?.clipboard?.readText) throw new Error('浏览器不允许读取剪贴板');
    const text = await globalThis.navigator.clipboard.readText();
    sendText(text);
    return text;
  };

  const receive = (message) => {
    if (closed) return null;
    const clipboard = clipboardOf(message);
    if (!clipboard) return null;
    const content = bytes(clipboard.content);
    if (!content) throw new Error('远端剪贴板内容格式错误');
    if (Number(clipboard.format) === TEXT_FORMAT) {
      const text = decode.decode(content);
      onText(text);
      return { format: 'text', text };
    }
    if (Number(clipboard.format) === IMAGE_RGBA_FORMAT) {
      const width = Number(clipboard.width);
      const height = Number(clipboard.height);
      if (!Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width <= 0 || height <= 0 || content.length !== width * height * 4) {
        throw new Error('远端图片剪贴板尺寸无效');
      }
      onImage({ content: content.slice(), width, height });
      return { format: 'image-rgba', content: content.slice(), width, height };
    }
    notice(`暂不支持远端剪贴板格式 ${clipboard.format}`);
    return { format: 'unsupported' };
  };

  const sendImage = ({ data, width, height } = {}) => {
    if (closed) throw new Error('clipboard is closed');
    const content = bytes(data);
    if (!content || !Number.isSafeInteger(width) || !Number.isSafeInteger(height) || width <= 0 || height <= 0 || content.length !== width * height * 4) {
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
