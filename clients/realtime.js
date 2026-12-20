/**
 * GameRealtime — Phoenix WebSocket client for gamend.
 *
 * Wraps Phoenix.Socket to provide helpers for common gamend channel topics.
 * The `phoenix` npm package is included as a dependency.
 *
 * Usage (browser / Node.js with bundler):
 *
 *   // Most apps open one from a signed-in GamendSession, which supplies the token:
 *   const realtime = gamend.realtime()
 *
 *   // An app that keeps its own tokens passes a function returning a valid
 *   // access token, sync or async. It runs before the first connect and after
 *   // every failed one, so a socket that reconnects after its 15-minute token
 *   // expired carries a fresh token.
 *   import { GameRealtime } from '@ughuuu/gamend'
 *   const realtime = new GameRealtime('https://your-server.com', getAccessToken)
 *
 *   // Join the authenticated user channel
 *   const userChannel = realtime.joinUserChannel(userId)
 *   userChannel.on('notification_created', (payload) => console.log('notification:', payload))
 *   userChannel.on('updated', (payload) => console.log('user updated:', payload))
 *
 *   // Join a lobby channel
 *   const lobbyChannel = realtime.joinLobbyChannel(lobbyId)
 *   lobbyChannel.on('updated', (payload) => console.log('lobby event:', payload))
 *
 *   realtime.disconnect()
 *
 * Dependency: `phoenix` (bundled with @ughuuu/gamend)
 */

import { Socket } from 'phoenix'
import { decodeEvent, registerMetaSchema, registerKvSchema } from './gamend_proto.js'

// The close code of a socket another one of the account took the place of.
const REPLACED_CODE = 4001

export class GameRealtime {
  /**
   * @param {string} serverUrl  - Base HTTP(S) or WS(S) server URL,
   *                              e.g. "https://game.example.com" or "wss://game.example.com"
   * @param {() => (string|Promise<string>)} getToken - Returns a valid JWT access
   *                              token. Called before the first connect and after
   *                              every failed connect, so a reconnect carries a
   *                              refreshed token. Return the cached token while
   *                              it is valid and refresh it when it is not.
   * @param {Object} socketOpts - Optional Phoenix.Socket constructor options.
   *                              Pass `format: 'protobuf'` to receive server
   *                              events as protobuf binary frames; channels
   *                              obtained through the join helpers decode them
   *                              transparently (timestamps become unix-ms
   *                              numbers, see proto/gamend_realtime.proto).
   */
  constructor(serverUrl, getToken, socketOpts = {}) {
    if (typeof getToken !== 'function') {
      throw new TypeError('GameRealtime: getToken must be a function returning the access token')
    }
    // Normalise URL: strip trailing slash, ensure ws(s):// scheme, append /socket
    const wsUrl =
      serverUrl
        .replace(/\/$/, '')
        .replace(/^http(s?):\/\//, (_m, s) => `ws${s}://`) + '/socket'

    const { format, ...opts } = socketOpts
    this._getToken = getToken
    this._token = null
    this._tokenRequest = null
    this._closed = false
    this._format = format === 'protobuf' ? 'protobuf' : 'json'
    this._socket = new Socket(wsUrl, { ...opts, params: () => this._socketParams() })
    // Phoenix reads params synchronously on every connect and cannot see why a
    // handshake failed (an expired token is a 403), so after any failure fetch
    // a token for its next retry, which it backs off from 10ms up to 5s.
    this._socket.onError(() => this._refreshToken())
    // Phoenix reconnects after any close it did not ask for. After this one
    // that would take the place back, and the two would take turns.
    this._replacedCallbacks = new Set()
    this._socket.onClose((event) => {
      if (event?.code !== REPLACED_CODE) return
      this._socket.disconnect()
      this._replacedCallbacks.forEach((callback) => callback())
    })
    /** @type {Map<string, Object>} topic → Phoenix Channel */
    this._channels = new Map()
    /** @type {Map<string, Object>} KV subscriptions to repeat on every rejoin */
    this._kvSubscriptions = new Map()
    // Channels joined before the token arrives are buffered by Phoenix.
    this._refreshToken().then(() => {
      if (!this._closed) this._socket.connect()
    })
  }

  /**
   * Registers the game's protobuf metadata schema for an entity (mirrors the
   * server plugin's UserMeta/LobbyMeta/GroupMeta/PartyMeta registration), so
   * decoded events expose `metadata` as a plain object in protobuf mode.
   * @param {string} entity - 'user' | 'lobby' | 'group' | 'party'
   * @param {Object|Function} schema - protobufjs class, or (Uint8Array) => value
   */
  registerMetaSchema(entity, schema) {
    registerMetaSchema(entity, schema)
  }

  /**
   * Registers the game's protobuf KV data schema for a key or '*'-suffixed
   * key prefix (mirrors the server plugin's kv_schemas/0 registration).
   * @param {string} pattern - e.g. 'loadout' or 'match:*'
   * @param {Object|Function} schema - protobufjs class, or (Uint8Array) => value
   */
  registerKvSchema(pattern, schema) {
    registerKvSchema(pattern, schema)
  }

  // ── Channel helpers ──────────────────────────────────────────────────────

  /**
   * Join the user channel for notifications, presence, and real-time events.
   * Topic: `"user:<userId>"`
   * @param {string|number} userId
   * @param {Object} params - Extra join params
   * @returns {Object} Phoenix Channel
   */
  joinUserChannel(userId, params = {}) {
    return this._join(`user:${userId}`, params)
  }

  /**
   * Join a lobby channel for in-lobby events (member joins/leaves, updates).
   * Topic: `"lobby:<lobbyId>"`
   * @param {string|number} lobbyId
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinLobbyChannel(lobbyId, params = {}) {
    return this._join(`lobby:${lobbyId}`, params)
  }

  /**
   * Join the global lobbies feed (lobby list changes).
   * Topic: `"lobbies"`
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinLobbiesChannel(params = {}) {
    return this._join('lobbies', params)
  }

  /**
   * Join a group channel for group events.
   * Topic: `"group:<groupId>"`
   * @param {string|number} groupId
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinGroupChannel(groupId, params = {}) {
    return this._join(`group:${groupId}`, params)
  }

  /**
   * Join the global groups feed.
   * Topic: `"groups"`
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinGroupsChannel(params = {}) {
    return this._join('groups', params)
  }

  /**
   * Join a party channel for party events.
   * Topic: `"party:<partyId>"`
   * @param {string|number} partyId
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinPartyChannel(partyId, params = {}) {
    return this._join(`party:${partyId}`, params)
  }

  /**
   * Watch one tournament, entered or not: its state, entry count and results.
   * Topic: `"tournament:<tournamentId>"`
   * @param {string} tournamentId
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinTournamentChannel(tournamentId, params = {}) {
    return this._join(`tournament:${tournamentId}`, params)
  }

  /**
   * Watch one leaderboard. Its events say to read it again and carry no scores.
   * Topic: `"leaderboard:<leaderboardId>"`
   * @param {string} leaderboardId
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinLeaderboardChannel(leaderboardId, params = {}) {
    return this._join(`leaderboard:${leaderboardId}`, params)
  }

  /**
   * Hear when the quest catalogue changes. The user channel has your progress.
   * Topic: `"quests"`
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinQuestsChannel(params = {}) {
    return this._join('quests', params)
  }

  // ── Push helpers ─────────────────────────────────────────────────────────

  /**
   * Push an event to a channel by topic. Returns a Phoenix Push object.
   * If no topic is given, pushes to the user channel.
   * @param {string} event
   * @param {Object} [payload={}]
   * @param {string} [topic] - defaults to the user channel
   * @returns {Object} Phoenix Push
   */
  push(event, payload = {}, topic) {
    const ch = topic ? this._channels.get(topic) : this._findUserChannel()
    if (!ch) {
      throw new Error(`No channel found${topic ? ` for topic "${topic}"` : ''}. Join it first.`)
    }
    return ch.push(event, payload)
  }

  /**
   * Call a plugin hook via the user channel. Returns a Promise.
   * @param {string} plugin
   * @param {string} fn
   * @param {Array}  [args=[]]
   * @param {string} [idempotencyKey] - Makes the call safe to send again: the
   *   server runs the function once for the key, and a call with the same key
   *   and args, over the socket, WebRTC or HTTP, answers what the first one
   *   answered. Make a key per action (`crypto.randomUUID()`) and keep it
   *   until the reply is in hand.
   * @returns {Promise<any>}
   */
  callHook(plugin, fn, args = [], idempotencyKey = undefined) {
    const payload = { plugin, fn, args }
    if (idempotencyKey) payload.idempotency_key = idempotencyKey
    return new Promise((resolve, reject) => {
      this.push('call_hook', payload)
        .receive('ok', (resp) => resolve(resp.data))
        .receive('error', (resp) => reject(new Error(resp.error || 'unknown_error')))
        .receive('timeout', () => reject(new Error('timeout')))
    })
  }

  /**
   * Hear `kv_updated` / `kv_deleted` for a row on the user channel. Repeated
   * when the channel rejoins, since a new channel holds no subscriptions.
   * @param {string} key
   * @param {{user_id?: string, lobby_id?: string}} [scope] - whose row it is
   * @returns {Promise<Object>} the server's reply, with the row
   */
  kvSubscribe(key, scope = {}) {
    const payload = { key, ...scope }
    this._kvSubscriptions.set(JSON.stringify(payload), payload)
    return this._userRequest('kv:subscribe', payload)
  }

  /**
   * Hear many rows in one message (`kv:subscribe_many`), at most 64 per call.
   * Each row is remembered and repeated when the channel rejoins, as
   * `kvSubscribe` does.
   * @param {Array<{key: string, user_id?: string, lobby_id?: string}>} rows
   * @returns {Promise<Object>} `{rows: [...]}`, one reply per row in order
   */
  kvSubscribeMany(rows) {
    rows.forEach((row) => this._kvSubscriptions.set(JSON.stringify(row), row))
    return this._userRequest('kv:subscribe_many', { rows })
  }

  /**
   * Stop hearing a row.
   * @param {string} key
   * @param {{user_id?: string, lobby_id?: string}} [scope]
   * @returns {Promise<Object>}
   */
  kvUnsubscribe(key, scope = {}) {
    const payload = { key, ...scope }
    this._kvSubscriptions.delete(JSON.stringify(payload))
    return this._userRequest('kv:unsubscribe', payload)
  }

  /**
   * A page of the caller's results.
   * @param {{kind?: string, status?: string, page?: number, page_size?: number}} [params]
   * @returns {Promise<Object>} `{data, meta}`
   */
  resultsList(params = {}) {
    return this._userRequest('results:list', params)
  }

  /**
   * One result and its stats.
   * @param {string} id
   * @returns {Promise<Object>}
   */
  resultsGet(id) {
    return this._userRequest('results:get', { id })
  }

  /**
   * A result's events, oldest first.
   * @param {string} id
   * @param {{after?: string, limit?: number}} [params]
   * @returns {Promise<Object>}
   */
  resultsEvents(id, params = {}) {
    return this._userRequest('results:events', { ...params, id })
  }

  /**
   * The server's clock, over a joined lobby channel.
   * @param {string} lobbyId
   * @returns {Promise<{server_now: number}>}
   */
  lobbyGetServerTime(lobbyId) {
    return this._topicRequest(`lobby:${lobbyId}`, 'get_server_time')
  }

  /**
   * Join a lobby's signaling room, for peer-to-peer WebRTC between its players.
   * Topic: `"signaling:<lobbyId>"`
   * @param {string} lobbyId
   * @param {Object} params
   * @returns {Object} Phoenix Channel
   */
  joinSignalingChannel(lobbyId, params = {}) {
    return this._join(`signaling:${lobbyId}`, params)
  }

  /** Send one peer an SDP offer. @returns {Promise<Object>} */
  signalingOffer(lobbyId, target, sdp) {
    return this._topicRequest(`signaling:${lobbyId}`, 'offer', { target, sdp })
  }

  /** Send one peer an SDP answer. @returns {Promise<Object>} */
  signalingAnswer(lobbyId, target, sdp) {
    return this._topicRequest(`signaling:${lobbyId}`, 'answer', { target, sdp })
  }

  /** Send one peer an ICE candidate. @returns {Promise<Object>} */
  signalingIce(lobbyId, target, candidate) {
    return this._topicRequest(`signaling:${lobbyId}`, 'ice', { target, candidate })
  }

  /** Send every peer in the room an SDP offer. @returns {Promise<Object>} */
  signalingBroadcastOffer(lobbyId, sdp) {
    return this._topicRequest(`signaling:${lobbyId}`, 'broadcast_offer', { sdp })
  }

  /** Who is in the room. @returns {Promise<Object>} */
  signalingListUsers(lobbyId) {
    return this._topicRequest(`signaling:${lobbyId}`, 'list_users')
  }

  /**
   * Join an arbitrary channel topic.
   * @param {string} topic  - Full Phoenix channel topic string
   * @param {Object} params - Join params
   * @returns {Object} Phoenix Channel
   */
  joinChannel(topic, params = {}) {
    return this._join(topic, params)
  }

  /**
   * Leave and remove a channel by topic.
   * @param {string} topic
   */
  leaveChannel(topic) {
    const ch = this._channels.get(topic)
    if (ch) {
      ch.leave()
      this._channels.delete(topic)
    }
  }

  /**
   * Retrieve an already-joined channel by topic.
   * @param {string} topic
   * @returns {Object|undefined} Phoenix Channel or undefined if not joined
   */
  channel(topic) {
    return this._channels.get(topic)
  }

  /**
   * Access the underlying Phoenix.Socket instance.
   * @returns {Object}
   */
  get socket() {
    return this._socket
  }

  /**
   * Hear that another connection of this account took this one's place: the
   * player signed in elsewhere, and the server keeps only the newest. The
   * socket stays closed; `realtime.socket.connect()` takes the place back and
   * rejoins the channels.
   * @param {() => void} callback
   * @returns {() => void} stops the callback
   */
  onReplaced(callback) {
    this._replacedCallbacks.add(callback)
    return () => this._replacedCallbacks.delete(callback)
  }

  /**
   * Disconnect the socket and leave all channels.
   */
  disconnect() {
    this._closed = true
    this._channels.forEach((ch) => { try { ch.leave() } catch (_) {} })
    this._channels.clear()
    this._socket.disconnect()
  }

  // ── Private ────────────────────────────────────────────────────────────────

  // A rejoined channel holds no subscriptions: send them again, 64 rows a message.
  _resubscribeKv(ch) {
    const rows = [...this._kvSubscriptions.values()]
    for (let i = 0; i < rows.length; i += 64) {
      ch.push('kv:subscribe_many', { rows: rows.slice(i, i + 64) })
    }
  }

  _join(topic, extraParams = {}) {
    if (this._channels.has(topic)) {
      return this._channels.get(topic)
    }
    // The socket carries the token; channels take no auth in their join params.
    const ch = this._socket.channel(topic, extraParams)
    if (this._format === 'protobuf') this._wrapBinaryDecode(ch)
    ch.join()
      .receive('ok', () => {
        if (topic.startsWith('user:')) this._resubscribeKv(ch)
      })
      .receive('error', (err) =>
        console.error(`GameRealtime: failed to join channel "${topic}"`, err)
      )
    this._channels.set(topic, ch)
    return ch
  }

  // One getToken call at a time. On a failure the socket keeps the token it
  // had (none at first); if the server rejects it, that failure asks again.
  _refreshToken() {
    if (!this._tokenRequest) {
      this._tokenRequest = Promise.resolve()
        .then(() => this._getToken())
        .then((token) => { this._token = token })
        .catch((err) => console.error('GameRealtime: getToken failed', err))
        .finally(() => { this._tokenRequest = null })
    }
    return this._tokenRequest
  }

  _socketParams() {
    return this._format === 'protobuf'
      ? { token: this._token, format: 'protobuf' }
      : { token: this._token }
  }

  // On protobuf sockets the server delivers mapped events as binary frames;
  // decode them before they reach `channel.on(...)` handlers so application
  // code sees plain objects in both formats.
  _wrapBinaryDecode(ch) {
    const originalTrigger = ch.trigger.bind(ch)
    ch.trigger = (event, payload, ref, joinRef) => {
      let decoded = payload
      if (payload instanceof ArrayBuffer || payload instanceof Uint8Array) {
        try {
          decoded = decodeEvent(ch.topic, event, payload) ?? payload
        } catch (err) {
          console.error(`GameRealtime: failed to decode "${event}" on ${ch.topic}`, err)
        }
      }
      return originalTrigger(event, decoded, ref, joinRef)
    }
  }

  _userRequest(event, payload) {
    return this._request(this._findUserChannel(), 'the user channel', event, payload)
  }

  _topicRequest(topic, event, payload = {}) {
    return this._request(this._channels.get(topic), `"${topic}"`, event, payload)
  }

  _request(channel, name, event, payload) {
    return new Promise((resolve, reject) => {
      if (!channel) {
        reject(new Error(`Not joined to ${name}. Join it first.`))
        return
      }
      channel.push(event, payload)
        .receive('ok', resolve)
        .receive('error', (resp) => reject(new Error(resp.error || 'unknown_error')))
        .receive('timeout', () => reject(new Error('timeout')))
    })
  }

  _findUserChannel() {
    for (const [topic, ch] of this._channels) {
      if (topic.startsWith('user:')) return ch
    }
    return undefined
  }
}

export default GameRealtime
