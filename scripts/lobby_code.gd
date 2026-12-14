extends RefCounted
class_name LobbyCode

## Crockford Base32 lobby code codec and input parser.
## - 6-char room codes (`XXX-XXX`) for zero-config LAN UDP auto-discovery.
## - 11-char direct codes (`XXXX-XXXX-XXX`) packing IPv4 (32 bits) + Port (16 bits) + 7-bit checksum (55 bits total).

const ALPHABET: String = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"


static func _normalize_chars(raw: String) -> String:
	var upper: String = raw.strip_edges().to_upper()
	var out: String = ""
	for i: int in range(upper.length()):
		var ch: String = upper.substr(i, 1)
		if ch == "-" or ch == " " or ch == "\t" or ch == "\n" or ch == "\r":
			continue
		if ch == "O":
			ch = "0"
		elif ch == "I" or ch == "L":
			ch = "1"
		out += ch
	return out


static func _is_valid_alphabet(norm: String) -> bool:
	if norm.is_empty():
		return false
	for i: int in range(norm.length()):
		if ALPHABET.find(norm.substr(i, 1)) < 0:
			return false
	return true


static func generate_room_code() -> String:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.randomize()
	var raw: String = ""
	for _i: int in range(6):
		var idx: int = rng.randi_range(0, ALPHABET.length() - 1)
		raw += ALPHABET.substr(idx, 1)
	return raw.substr(0, 3) + "-" + raw.substr(3, 3)


static func normalize_room_code(raw: String) -> String:
	var norm: String = _normalize_chars(raw)
	if norm.length() != 6 or not _is_valid_alphabet(norm):
		return ""
	return norm


static func _compute_checksum7(a: int, b: int, c: int, d: int, port: int) -> int:
	var p_lo: int = port & 0xFF
	var p_hi: int = (port >> 8) & 0xFF
	var sum: int = a * 31 + b * 17 + c * 13 + d * 7 + p_lo * 5 + p_hi * 3
	return (sum ^ 0x5A) & 0x7F


static func _parse_ipv4_octets(ip: String) -> Array[int]:
	var parts: PackedStringArray = ip.strip_edges().split(".", false)
	if parts.size() != 4:
		return []
	var octets: Array[int] = []
	for part: String in parts:
		if not part.is_valid_int():
			return []
		var val: int = part.to_int()
		if val < 0 or val > 255:
			return []
		octets.append(val)
	return octets


static func encode_ipv4_port(ip: String, port: int) -> String:
	var octets: Array[int] = _parse_ipv4_octets(ip)
	if octets.size() != 4 or port < 1 or port > 65535:
		return ""
	var a: int = octets[0]
	var b: int = octets[1]
	var c: int = octets[2]
	var d: int = octets[3]
	var payload_48: int = (((a << 24) | (b << 16) | (c << 8) | d) << 16) | (port & 0xFFFF)
	var chk_7: int = _compute_checksum7(a, b, c, d, port)
	var packed: int = (payload_48 << 7) | chk_7

	var raw: String = ""
	for i: int in range(11):
		var shift: int = 50 - i * 5
		var digit: int = (packed >> shift) & 0x1F
		raw += ALPHABET.substr(digit, 1)

	return raw.substr(0, 4) + "-" + raw.substr(4, 4) + "-" + raw.substr(8, 3)


static func decode_ipv4_port(code: String) -> Dictionary:
	var norm: String = _normalize_chars(code)
	if norm.length() != 11:
		return {"ok": false, "error": "Direct lobby code must be 11 characters."}
	if not _is_valid_alphabet(norm):
		return {"ok": false, "error": "Lobby code contains invalid characters."}

	var packed: int = 0
	for i: int in range(11):
		var digit: int = ALPHABET.find(norm.substr(i, 1))
		if digit < 0:
			return {"ok": false, "error": "Lobby code contains invalid characters."}
		packed = (packed << 5) | digit

	var chk_7: int = packed & 0x7F
	var payload_48: int = packed >> 7
	var port: int = payload_48 & 0xFFFF
	var ip_int: int = payload_48 >> 16
	var a: int = (ip_int >> 24) & 0xFF
	var b: int = (ip_int >> 16) & 0xFF
	var c: int = (ip_int >> 8) & 0xFF
	var d: int = ip_int & 0xFF

	if port < 1 or port > 65535:
		return {"ok": false, "error": "Lobby code has an invalid port."}
	if chk_7 != _compute_checksum7(a, b, c, d, port):
		return {"ok": false, "error": "Invalid lobby code checksum."}

	return {
		"ok": true,
		"ip": "%d.%d.%d.%d" % [a, b, c, d],
		"port": port,
	}


static func parse_join_input(raw: String, default_port: int = 7777) -> Dictionary:
	var trimmed: String = raw.strip_edges()
	if trimmed.is_empty():
		return {"type": "invalid", "error": "Enter a lobby code."}

	# Check direct host[:port] formats (localhost or IPv4).
	if trimmed.to_lower() == "localhost":
		return {"type": "direct", "ip": "127.0.0.1", "port": default_port}

	if trimmed.contains(":"):
		var host_port: PackedStringArray = trimmed.split(":", false)
		if host_port.size() == 2 and host_port[1].is_valid_int():
			var p: int = host_port[1].to_int()
			if p >= 1 and p <= 65535:
				var h: String = host_port[0].strip_edges()
				if h.to_lower() == "localhost":
					return {"type": "direct", "ip": "127.0.0.1", "port": p}
				if _parse_ipv4_octets(h).size() == 4:
					return {"type": "direct", "ip": h, "port": p}
		return {"type": "invalid", "error": "Invalid IP:Port address."}

	if _parse_ipv4_octets(trimmed).size() == 4:
		return {"type": "direct", "ip": trimmed, "port": default_port}

	var norm: String = _normalize_chars(trimmed)
	if norm.length() == 6 and _is_valid_alphabet(norm):
		return {"type": "lan_code", "code": norm}

	if norm.length() == 11:
		var decoded: Dictionary = decode_ipv4_port(norm)
		if bool(decoded.get("ok", false)):
			return {"type": "direct", "ip": String(decoded["ip"]), "port": int(decoded["port"])}
		return {"type": "invalid", "error": String(decoded.get("error", "Invalid lobby code."))}

	return {"type": "invalid", "error": "Invalid lobby code format."}
