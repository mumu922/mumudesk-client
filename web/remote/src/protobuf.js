// The Web adapters use snake_case and {$case, [case]: value}. protobuf-es
// uses the descriptor's localName and {case, value}, including nested oneofs.
import { ScalarType, create, fileDesc, fromBinary, toBinary } from './vendor/protobuf-es-2.17.0/protobuf.js';
import { message, rendezvous } from './protobuf-schema.js';

const Message = fileDesc(message).messages.find(m => m.name === 'Message');
const IdPk = fileDesc(rendezvous).messages.find(m => m.name === 'IdPk');

function bytes(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  throw new TypeError('Expected protobuf bytes');
}

function scalar(field, value) {
  if (field.message) return toNative(field.message, value);
  switch (field.scalar) {
    case ScalarType.BYTES: return bytes(value);
    case ScalarType.STRING: if (typeof value === 'string') return value; break;
    case ScalarType.BOOL: if (typeof value === 'boolean') return value; break;
    case ScalarType.DOUBLE: if (Number.isFinite(value)) return value; break;
    case ScalarType.INT64:
    case ScalarType.UINT64:
      // Reject rounded JS numbers before they can become a different session id.
      if (Number.isSafeInteger(value) || typeof value === 'bigint' ||
          (typeof value === 'string' && /^-?\d+$/.test(value))) {
        return field.longAsString ? String(value) : BigInt(value);
      }
      break;
    default: if (Number.isInteger(value)) return value; // integer and enum fields
  }
  throw new TypeError('Invalid protobuf value for ' + field.name);
}

function toNative(schema, input) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new TypeError('Expected ' + schema.name);
  const result = {};
  for (let [name, value] of Object.entries(input)) {
    if (value == null) continue;
    const oneof = schema.oneofs.find(o => o.name === name);
    if (oneof) {
      name = value.$case;
      value = value[name];
    }
    const field = schema.fields.find(f => f.name === name);
    if (!field || value == null || (oneof && oneof !== field.oneof)) {
      throw new TypeError('Invalid protobuf field in ' + schema.name + ': ' + name);
    }
    if (field.oneof) {
      const group = field.oneof.localName;
      if (result[group]) throw new TypeError('Conflicting protobuf fields in ' + schema.name);
      result[group] = { case: field.localName, value: scalar(field, value) };
    } else if (field.fieldKind === 'list') {
      if (!Array.isArray(value)) throw new TypeError('Expected array for ' + name);
      result[field.localName] = value.map(v => scalar(field, v));
    } else result[field.localName] = scalar(field, value);
  }
  return result;
}

function fromNative(schema, input) {
  const result = {};
  for (const field of schema.fields) {
    const group = field.oneof && input[field.oneof.localName];
    if (group && group.case !== field.localName) continue;
    const value = group ? group.value : input[field.localName];
    if (value == null) continue;
    const convert = v => {
      if (field.message) return fromNative(field.message, v);
      if (typeof v !== 'bigint') return v;
      return Number.isSafeInteger(Number(v)) ? Number(v) : String(v);
    };
    const body = field.fieldKind === 'list' ? value.map(convert) : convert(value);
    if (field.oneof) result[field.oneof.name] = { $case: field.name, [field.name]: body };
    else result[field.name] = body;
  }
  return result;
}

export function encode(message) {
  const native = toNative(Message, message);
  if (!native.union) throw new TypeError('Missing protobuf message type');
  return toBinary(Message, create(Message, native));
}

export function decode(data) {
  return fromNative(Message, fromBinary(Message, bytes(data), { readUnknownFields: false }));
}

// The caller verifies the signed envelope first and checks the returned
// identity and DTLS binding. Parsing an IdPk alone never authenticates a peer.
export function decodeIdPk(data) {
  return fromNative(IdPk, fromBinary(IdPk, bytes(data), { readUnknownFields: false }));
}

export const protobuf = Object.freeze({ encode, decode });
