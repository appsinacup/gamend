/**
 * GamendProto — protobuf event decoding for gamend realtime transports.
 *
 * Decodes by the server's `GamendWeb.EventCodec` mapping (single wire
 * contract: proto/gamend_realtime.proto), as `gamend_event_messages.js`
 * (generated from both) gives it: one generic walk, no code per event.
 * Used by GameRealtime when constructed with `format: 'protobuf'` and by
 * GameWebRTC DataChannels negotiated with `protocol: 'protobuf'`.
 *
 * Decoded payloads differ from JSON payloads in two documented ways:
 *   - timestamps are unix-millisecond numbers (`*_ms` suffixed fields)
 *   - arbitrary JSON values (metadata, KV data) are already parsed from
 *     their bytes form back into JS values
 */

import { gamend } from './gamend_realtime.pb.js'
import { EVENT_MESSAGES, MESSAGE_FIELDS } from './gamend_event_messages.js'

const PB = gamend.realtime.v1

const td = new TextDecoder()

// Game-registered metadata schemas: entity ('user'|'lobby'|'group'|'party')
// -> protobufjs message class (or a custom (bytes) => value decoder).
const metaSchemas = {}

/**
 * Registers the game's metadata schema for an entity so decoded events expose
 * `metadata` as a plain object (mirrors the plugin-side UserMeta/LobbyMeta/...
 * registration). Without a registration, binary metadata is left on the
 * payload as raw `metadata_pb` bytes.
 *
 * @param {string} entity - 'user' | 'lobby' | 'group' | 'party'
 * @param {Object|Function} schema - protobufjs class, or (Uint8Array) => value
 */
export function registerMetaSchema(entity, schema) {
  metaSchemas[entity] = schema
}

// Game-registered KV data schemas: exact key or '*'-suffixed prefix pattern
// -> protobufjs class (or a custom (bytes) => value decoder). Mirrors the
// plugin's kv_schemas/0 registration.
const kvSchemas = { exact: {}, prefixes: [] }

/**
 * Registers the game's KV data schema for a key or key-prefix pattern
 * (e.g. 'loadout' or 'match:*'). Exact keys win; longest prefix wins.
 * @param {string} pattern
 * @param {Object|Function} schema - protobufjs class, or (Uint8Array) => value
 */
export function registerKvSchema(pattern, schema) {
  if (pattern.endsWith('*')) {
    kvSchemas.prefixes.push([pattern.slice(0, -1), schema])
    kvSchemas.prefixes.sort((a, b) => b[0].length - a[0].length)
  } else {
    kvSchemas.exact[pattern] = schema
  }
}

function kvSchemaFor(key) {
  if (kvSchemas.exact[key]) return kvSchemas.exact[key]
  const hit = kvSchemas.prefixes.find(([prefix]) => key.startsWith(prefix))
  return hit ? hit[1] : null
}

// The game's schema for a metadata map: the message it rides in names whose
// it is (a Lobby's is the lobby's, a member's or a brief's is the user's).
function entityOf(message) {
  return { Lobby: 'lobby', Group: 'group', Party: 'party' }[message] || 'user'
}

function withSchema(schema, bytes) {
  return typeof schema === 'function'
    ? schema(bytes)
    : schema.toObject(schema.decode(bytes), { defaults: true, longs: Number })
}

// A game's own protobuf in a bytes field (`metadata_pb`, a KV entry's
// `data_pb`), decoded by the schema it registered; undefined without one.
function decodeOwn(message, field, bytes, decoded) {
  if (field === 'metadata_pb') {
    const schema = metaSchemas[entityOf(message)]
    return schema ? withSchema(schema, bytes) : undefined
  }
  if (field === 'data_pb' && message === 'KvEntry') {
    const schema = kvSchemaFor(decoded.key || '')
    return schema ? withSchema(schema, bytes) : undefined
  }
  return undefined
}

const LONGS = new Set(['Int64', 'Uint64', 'Sint64'])

function scalar(type, value) {
  if (LONGS.has(type) && typeof value !== 'number') {
    return value && typeof value.toNumber === 'function' ? value.toNumber() : Number(value)
  }
  return value
}

function defaultOf(type) {
  if (type === 'Bool') return false
  if (type === 'String') return ''
  return 0
}

// A bytes field: `X_json` parsed as `X` (`{}` when empty or not JSON), a
// game's own protobuf through its schema, anything else left as bytes.
function putBytes(out, message, name, bytes) {
  if (name.endsWith('_json')) {
    let parsed = {}
    if (bytes && bytes.length) {
      try {
        parsed = JSON.parse(td.decode(bytes))
      } catch {
        parsed = {}
      }
    }
    out[name.slice(0, -5)] = parsed
    return
  }
  if (!bytes || !bytes.length) return
  const own = decodeOwn(message, name, bytes, out)
  if (own !== undefined) {
    out[name.endsWith('_pb') ? name.slice(0, -3) : name] = own
  } else {
    out[name] = bytes
  }
}

// A list or map the server left out as unchanged: the message has a
// `has_<name>` flag beside it and it is not true (`Lobby.has_members`).
function withheld(fields, out, name) {
  const flag = `has_${name}`
  return fields.some((field) => field[1] === flag) && out[flag] !== true
}

function convert(type, value) {
  return MESSAGE_FIELDS[type] ? shape(type, value) : scalar(type, value)
}

/**
 * A decoded message as its event's JSON-mode payload, the way every Gamend
 * SDK shapes it (`clients/cpp_template/src/proto.cpp`): what came on the
 * wire, then proto3's left-out zeros filled (JSON mode sends them), except an
 * explicitly optional field, and a list or map beside a `has_X` that is not
 * true. `MESSAGE_FIELDS` is generated from the `.proto`.
 */
function shape(message, msg) {
  const fields = MESSAGE_FIELDS[message]
  const out = {}
  const bytes = []
  for (const [, name, label, type] of fields) {
    const value = msg[name]
    if (label === 'Map') {
      if (value && Object.keys(value).length) {
        out[name] = Object.fromEntries(
          Object.entries(value).map(([key, item]) => [key, convert(type, item)])
        )
      }
    } else if (label === 'Repeated') {
      if (value && value.length) out[name] = Array.from(value, (item) => convert(type, item))
    } else if (Object.prototype.hasOwnProperty.call(msg, name) && value != null) {
      if (type === 'Bytes') bytes.push([name, value])
      else out[name] = convert(type, value)
    }
  }
  for (const [name, value] of bytes.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) {
    putBytes(out, message, name, value)
  }
  for (const [, name, label, type] of fields) {
    if ((label === 'Repeated' || label === 'Map') && withheld(fields, out, name)) continue
    if (label === 'Repeated') {
      if (!(name in out)) out[name] = []
    } else if (label === 'Map') {
      if (!(name in out)) out[name] = {}
    } else if (label === 'Singular') {
      if (type === 'Bytes') {
        if (!bytes.some(([b]) => b === name)) putBytes(out, message, name, null)
      } else if (!(name in out) && !MESSAGE_FIELDS[type]) {
        out[name] = defaultOf(type)
      }
    }
  }
  return out
}

/** Which message a binary `event` on a `kind` of topic carries, or null. */
function messageOf(kind, event) {
  const row =
    EVENT_MESSAGES.find(([k, e]) => k === kind && e === event) ||
    EVENT_MESSAGES.find(([k, e]) => k === '*' && e === event)
  return row ? row[2] : null
}

/**
 * Decodes a binary event payload received on `topic` for `event`.
 * Returns the decoded object, or null when the event has no protobuf
 * mapping (callers should treat the frame as opaque).
 *
 * @param {string} topic  - Phoenix topic, e.g. "user:<id>" or "lobby:<id>"
 * @param {string} event  - event name, e.g. "updated"
 * @param {ArrayBuffer|Uint8Array} data
 */
export function decodeEvent(topic, event, data) {
  const message = messageOf(topic.split(':', 1)[0], event)
  if (!message || !PB[message]) return null
  const bin = data instanceof Uint8Array ? data : new Uint8Array(data)
  return shape(message, PB[message].decode(bin))
}

/** Raw generated messages, for advanced use (RtcEnvelope etc.). */
export { PB }
