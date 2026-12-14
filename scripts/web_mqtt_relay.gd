extends RefCounted
class_name WebMqttRelay

## Lightweight MQTT 3.1.1 over WebSocket (WSS) client in pure GDScript.
## Enables zero-backend, cross-platform (GitHub Pages Web <-> Desktop) online
## multiplayer via 6-character lobby codes over public WSS brokers.

const DEFAULT_BROKERS: PackedStringArray = [
	"wss://broker.hivemq.com:8884/mqtt",
	"wss://broker.emqx.io:8884/mqtt",
	"wss://test.mosquitto.org:8081",
]

signal connected_to_broker(broker_url: String)
signal disconnected_from_broker(reason: String)
signal connection_failed(reason: String)
signal message_received(topic: String, payload: PackedByteArray)

var _ws: WebSocketPeer = null
var _brokers: PackedStringArray = DEFAULT_BROKERS
var _broker_idx: int = 0
var _connecting: bool = false
var _mqtt_connected: bool = false
var _sent_connect: bool = false
var _connect_timer: float = 0.0
var _ping_timer: float = 0.0
var _ping_sent_ms: int = 0
var _rtt_ms: int = -1
var _packet_id: int = 1
var _rx_buffer: PackedByteArray = PackedByteArray()
var _pending_subscribes: Array[String] = []
var _client_id: String = ""


func is_broker_connected() -> bool:
	return _mqtt_connected and _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN


func get_ping_ms() -> int:
	return _rtt_ms


func connect_to_brokers(custom_brokers: PackedStringArray = PackedStringArray()) -> void:
	disconnect_relay("")
	_brokers = custom_brokers if not custom_brokers.is_empty() else DEFAULT_BROKERS
	_broker_idx = 0
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	_client_id = "acai_%08x" % rng.randi()
	_start_next_broker()


func disconnect_relay(reason: String = "") -> void:
	var was_open: bool = _mqtt_connected
	if _ws != null:
		if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN and _mqtt_connected:
			_ws.send(PackedByteArray([0xE0, 0x00]), WebSocketPeer.WRITE_MODE_BINARY)
		_ws.close()
	_ws = null
	_connecting = false
	_mqtt_connected = false
	_sent_connect = false
	_connect_timer = 0.0
	_ping_timer = 0.0
	_rtt_ms = -1
	_rx_buffer.clear()
	_pending_subscribes.clear()
	if was_open and not reason.is_empty():
		disconnected_from_broker.emit(reason)


func subscribe(topic: String) -> void:
	if topic.is_empty():
		return
	if not is_broker_connected():
		if not _pending_subscribes.has(topic):
			_pending_subscribes.append(topic)
		return
	_send_subscribe(topic)


func publish(topic: String, payload: PackedByteArray) -> void:
	if not is_broker_connected():
		return
	var topic_bytes: PackedByteArray = topic.to_utf8_buffer()
	var body: PackedByteArray = PackedByteArray()
	body.append_array(_encode_u16(topic_bytes.size()))
	body.append_array(topic_bytes)
	body.append_array(payload)

	var pkt: PackedByteArray = PackedByteArray([0x30]) # PUBLISH QoS 0
	pkt.append_array(_encode_remaining_length(body.size()))
	pkt.append_array(body)
	_ws.send(pkt, WebSocketPeer.WRITE_MODE_BINARY)


func poll(delta: float) -> void:
	if _ws == null:
		return
	_ws.poll()
	var state: int = _ws.get_ready_state()

	if state == WebSocketPeer.STATE_CONNECTING:
		_connect_timer += delta
		if _connect_timer >= 5.0:
			_try_fallback_or_fail("WebSocket relay timed out.")
		return

	if state == WebSocketPeer.STATE_OPEN:
		if not _sent_connect:
			_sent_connect = true
			_send_connect()
		elif not _mqtt_connected:
			_connect_timer += delta
			if _connect_timer >= 6.0:
				_try_fallback_or_fail("MQTT handshake timed out.")
		else:
			_ping_timer += delta
			if _ping_timer >= 15.0:
				_ping_timer = 0.0
				_ping_sent_ms = Time.get_ticks_msec()
				_ws.send(PackedByteArray([0xC0, 0x00]), WebSocketPeer.WRITE_MODE_BINARY)

		while _ws.get_available_packet_count() > 0:
			var chunk: PackedByteArray = _ws.get_packet()
			if not chunk.is_empty():
				_rx_buffer.append_array(chunk)
		_drain_rx_packets()
		return

	if state == WebSocketPeer.STATE_CLOSED:
		if _connecting and not _mqtt_connected:
			_try_fallback_or_fail("Could not connect to WebSocket relay.")
		elif _mqtt_connected:
			disconnect_relay("Relay connection closed.")


func _start_next_broker() -> void:
	if _broker_idx >= _brokers.size():
		_connecting = false
		_ws = null
		connection_failed.emit("All WebSocket relay servers unreachable.")
		return

	var url: String = _brokers[_broker_idx]
	_ws = WebSocketPeer.new()
	_ws.supported_protocols = PackedStringArray(["mqtt"])
	_ws.inbound_buffer_size = 524288
	_ws.outbound_buffer_size = 524288
	_connecting = true
	_mqtt_connected = false
	_sent_connect = false
	_connect_timer = 0.0
	_rx_buffer.clear()

	var err: Error = _ws.connect_to_url(url)
	if err != OK:
		_try_fallback_or_fail("WebSocket init failed (%d)." % err)


func _try_fallback_or_fail(err_msg: String) -> void:
	if _ws != null:
		_ws.close()
	_ws = null
	_broker_idx += 1
	if _broker_idx < _brokers.size():
		_start_next_broker()
	else:
		_connecting = false
		connection_failed.emit(err_msg)


func _send_connect() -> void:
	var cid: PackedByteArray = _client_id.to_utf8_buffer()
	var body: PackedByteArray = PackedByteArray([
		0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, # "MQTT"
		0x04,                               # Protocol level 4 (3.1.1)
		0x02,                               # Clean session
		0x00, 0x2D,                         # Keep-alive 45s
	])
	body.append_array(_encode_u16(cid.size()))
	body.append_array(cid)

	var pkt: PackedByteArray = PackedByteArray([0x10]) # CONNECT
	pkt.append_array(_encode_remaining_length(body.size()))
	pkt.append_array(body)
	_ws.send(pkt, WebSocketPeer.WRITE_MODE_BINARY)


func _send_subscribe(topic: String) -> void:
	var topic_bytes: PackedByteArray = topic.to_utf8_buffer()
	var pid: int = _packet_id
	_packet_id = (_packet_id % 65530) + 1

	var body: PackedByteArray = PackedByteArray()
	body.append_array(_encode_u16(pid))
	body.append_array(_encode_u16(topic_bytes.size()))
	body.append_array(topic_bytes)
	body.append(0x00) # QoS 0

	var pkt: PackedByteArray = PackedByteArray([0x82]) # SUBSCRIBE
	pkt.append_array(_encode_remaining_length(body.size()))
	pkt.append_array(body)
	_ws.send(pkt, WebSocketPeer.WRITE_MODE_BINARY)


func _drain_rx_packets() -> void:
	while _rx_buffer.size() >= 2:
		var b0: int = _rx_buffer[0]
		var mult: int = 1
		var rem_len: int = 0
		var header_len: int = 1
		var valid_len: bool = false

		for i: int in range(1, mini(_rx_buffer.size(), 5)):
			var enc: int = _rx_buffer[i]
			rem_len += (enc & 0x7F) * mult
			header_len += 1
			if (enc & 0x80) == 0:
				valid_len = true
				break
			mult *= 128

		if not valid_len:
			if _rx_buffer.size() >= 5:
				_rx_buffer.clear()
			return

		var total_len: int = header_len + rem_len
		if _rx_buffer.size() < total_len:
			return

		var body: PackedByteArray = _rx_buffer.slice(header_len, total_len)
		_rx_buffer = _rx_buffer.slice(total_len)
		_handle_mqtt_packet(b0, body)


func _handle_mqtt_packet(b0: int, body: PackedByteArray) -> void:
	var ptype: int = (b0 >> 4) & 0x0F
	match ptype:
		2: # CONNACK
			if body.size() >= 2 and body[1] == 0:
				_mqtt_connected = true
				_connecting = false
				_ping_timer = 0.0
				_rtt_ms = 0
				for t: String in _pending_subscribes:
					_send_subscribe(t)
				_pending_subscribes.clear()
				var url: String = _brokers[_broker_idx] if _broker_idx < _brokers.size() else ""
				connected_to_broker.emit(url)
			else:
				_try_fallback_or_fail("MQTT CONNACK rejected.")
		3: # PUBLISH
			if body.size() < 2:
				return
			var topic_len: int = (body[0] << 8) | body[1]
			var idx: int = 2 + topic_len
			if body.size() < idx:
				return
			var topic: String = body.slice(2, idx).get_string_from_utf8()
			var qos: int = (b0 >> 1) & 0x03
			if qos > 0:
				idx += 2
			if idx > body.size():
				return
			var payload: PackedByteArray = body.slice(idx)
			message_received.emit(topic, payload)
		13: # PINGRESP
			if _ping_sent_ms > 0:
				_rtt_ms = maxi(Time.get_ticks_msec() - _ping_sent_ms, 1)


static func _encode_u16(val: int) -> PackedByteArray:
	return PackedByteArray([(val >> 8) & 0xFF, val & 0xFF])


static func _encode_remaining_length(length: int) -> PackedByteArray:
	var out: PackedByteArray = PackedByteArray()
	var x: int = length
	while true:
		var enc: int = x % 128
		x = int(x / 128)
		if x > 0:
			enc = enc | 0x80
		out.append(enc)
		if x <= 0:
			break
	return out
