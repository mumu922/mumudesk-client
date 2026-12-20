// npm fzstd 0.1.1, unmodified esm/index.mjs (MIT, see vendor/fzstd-0.1.1/LICENSE).
// https://registry.npmjs.org/fzstd/-/fzstd-0.1.1.tgz
// sha512-dkuVSOKKwh3eas5VkJy1AW1vFpet8TA/fGmVA5krThl8YcOVE/8ZIoEA1+U1vEn5ckxxhLirSdY837azmbaNHA==
import { Decompress } from './vendor/fzstd-0.1.1/index.js';

const MAX_OUTPUT = 64 * 1024 * 1024;
const MAX_WINDOW = 8 * 1024 * 1024;
const MAX_BLOCKS = 1024;
const MAX_BLOCK = 128 * 1024;

// hbb_common sends one dictionary-free, checksum-free frame per message.
// Inspect the complete envelope before fzstd can allocate a history window or
// process an unchecked second frame. Streaming encoders may omit content size.
function inspectFrame(input, limit) {
  const view = new DataView(input.buffer, input.byteOffset, input.byteLength);
  if (input.length < 9 || view.getUint32(0, true) !== 0xfd2fb528) throw new Error('zstd 帧头无效');
  const flags = input[4];
  if (flags & 0x0f) throw new Error('不支持带字典、校验和或保留位的 zstd 帧');
  const single = Boolean(flags & 32);
  const code = flags >>> 6;
  const sizeBytes = code ? 2 ** code : Number(single);
  let offset = single ? 5 : 6;
  if (offset + sizeBytes + 3 > input.length) throw new Error('zstd 帧不完整');
  let size;
  if (sizeBytes === 1) size = input[offset];
  if (sizeBytes === 2) size = 256 + view.getUint16(offset, true);
  if (sizeBytes >= 4) size = view.getUint32(offset, true);
  if ((sizeBytes === 8 && view.getUint32(offset + 4, true) !== 0) || size > limit) {
    throw new Error('zstd 解压大小超过上限');
  }
  offset += sizeBytes;
  const descriptor = input[5];
  const window = single ? size : 2 ** (10 + (descriptor >>> 3)) * (1 + (descriptor & 7) / 8);
  if (window > MAX_WINDOW) throw new Error('zstd 窗口超过上限');
  const blockMax = Math.min(window, MAX_BLOCK);
  for (let count = 0; count < MAX_BLOCKS; count++) {
    if (offset + 3 > input.length) throw new Error('zstd 块不完整');
    const header = view.getUint16(offset, true) | (input[offset + 2] << 16);
    const type = (header >>> 1) & 3;
    const length = header >>> 3;
    if (type === 3 || length > blockMax || (type === 2 && !length)) throw new Error('zstd 块无效');
    offset += 3 + (type === 1 ? 1 : length);
    if (offset > input.length) throw new Error('zstd 块不完整');
    if (header & 1) {
      if (offset !== input.length) throw new Error('zstd 帧尾存在多余数据');
      return size;
    }
  }
  throw new Error('zstd 块数量超过上限');
}

export function decompress(bytes, limit) {
  if (!(bytes instanceof Uint8Array)) throw new TypeError('zstd 输入需要字节数组');
  if (!Number.isSafeInteger(limit) || limit < 0 || limit > MAX_OUTPUT) throw new RangeError('zstd 输出上限无效');
  if (bytes.length > MAX_OUTPUT) throw new Error('zstd 压缩数据超过上限');
  const declared = inspectFrame(bytes, limit);
  const chunks = [];
  let total = 0;
  const decoder = new Decompress((chunk) => {
    total += chunk.length;
    if (total > (declared ?? limit)) throw new Error('zstd 解压大小超过上限');
    if (chunk.length) chunks.push(chunk);
  });
  decoder.push(bytes, true);
  if (declared !== undefined && declared !== total) throw new Error('zstd 解压大小与声明不符');
  if (chunks.length === 1) return chunks[0];
  const output = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) { output.set(chunk, offset); offset += chunk.length; }
  return output;
}
