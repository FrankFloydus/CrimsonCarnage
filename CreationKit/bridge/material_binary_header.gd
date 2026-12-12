extends RefCounted

const BINARY_MAGIC := "RSRC"
const COMPRESSED_MAGIC := "RSCC"
const MAX_HEADER_BYTES := 4096
const MAX_BLOCK_BYTES := 64 * 1024
const MIN_UID_HEADER_BYTES := 44
const HAS_UID := 1 << 1


static func is_compressed(path: String) -> bool:
	var source := FileAccess.open(path, FileAccess.READ)
	return source != null and source.get_buffer(4).get_string_from_ascii() == COMPRESSED_MAGIC


static func uid(path: String) -> int:
	# Non-editor ResourceLoader UID queries depend on the editor's last filesystem scan.
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null:
		return ResourceUID.INVALID_ID
	var magic := source.get_buffer(4).get_string_from_ascii()
	var bytes := PackedByteArray()
	if magic == BINARY_MAGIC:
		bytes = source.get_buffer(MAX_HEADER_BYTES)
	elif magic == COMPRESSED_MAGIC:
		bytes = _decompress_header(source)
	if bytes.size() < MIN_UID_HEADER_BYTES:
		return ResourceUID.INVALID_ID

	var header := StreamPeerBuffer.new()
	header.data_array = bytes
	var order := header.get_u32()
	if order > 1:
		return ResourceUID.INVALID_ID
	header.big_endian = order == 1
	# Five 32-bit header fields precede the sized resource type string.
	header.seek(20)
	var type_size := header.get_u32()
	if type_size == 0 or type_size > bytes.size() - MIN_UID_HEADER_BYTES:
		return ResourceUID.INVALID_ID
	header.seek(header.get_position() + type_size + 8) # Skip the type and metadata offset.
	var flags := header.get_u32()
	var value := header.get_64()
	return value if (flags & HAS_UID) != 0 and value >= 0 else ResourceUID.INVALID_ID


static func _decompress_header(source: FileAccess) -> PackedByteArray:
	var length := source.get_length()
	if length < 20:
		return PackedByteArray()
	var mode := source.get_32()
	var block_size := source.get_32()
	var total := source.get_32()
	if mode > FileAccess.COMPRESSION_BROTLI or block_size < 64 or block_size > MAX_BLOCK_BYTES or total < MIN_UID_HEADER_BYTES:
		return PackedByteArray()
	@warning_ignore("integer_division")
	var block_count := total / block_size + 1
	var data_offset := 16 + block_count * 4
	if data_offset >= length:
		return PackedByteArray()

	var result := PackedByteArray()
	var remaining := mini(total, MAX_HEADER_BYTES)
	var index := 0
	while remaining > 0:
		source.seek(16 + index * 4)
		var packed_size := source.get_32()
		if packed_size == 0 or packed_size > 2 * MAX_BLOCK_BYTES or packed_size > length - data_offset:
			return PackedByteArray()
		source.seek(data_offset)
		var unpacked_size := mini(block_size, total - index * block_size)
		var unpacked := source.get_buffer(packed_size).decompress(unpacked_size, mode)
		if unpacked.size() != unpacked_size:
			return PackedByteArray()
		var keep := mini(unpacked_size, remaining)
		result.append_array(unpacked.slice(0, keep))
		remaining -= keep
		data_offset += packed_size
		index += 1
	return result
