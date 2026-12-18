extends Node

# Hanya menerima permintaan kamera virtual di komputer yang sama.
const PORT := 18765
var port := PORT
var snapshot: Callable
const LANES := ["Utara","Timur","Selatan","Barat"]
const LABELS := ["Mati","Ringan","Sedang","Kuat"]
const LEVELS := [0.0,0.035,0.083,0.16]
const SIZE := Vector2i(640,360)
const SHADER := preload("res://mirota/noise.gdshader")
const MAX_LINE := 65536
const PERIOD_MS := 200
var level := 1
var revision := 0
var frame_id := 0
var results := {}
var result_frame := 0
var lane := ""
var server := TCPServer.new()
var peer: StreamPeerTCP
var cameras := {}
var targets := {}
var filters := {}
var live_filter: ColorRect
var input := PackedByteArray()
var output := PackedByteArray()
var requested := false
var capturing := false
var last_io := 0
var last_batch := 0
var last_result := 0
var process_id := -1
var status := "Lampiu siap"
var boxes_visible := true
signal refreshed

func setup(source: Node3D) -> void:
    for name_lane in LANES:
        cameras[name_lane] = source.get_node(name_lane)
    live_filter = _filter(self)
    if server.listen(port, "127.0.0.1") != OK:
        status = "Port %d dipakai" % port
    _sync_preview()

func _filter(parent: Node) -> ColorRect:
    var layer := CanvasLayer.new()
    layer.layer = 1
    parent.add_child(layer)
    var rect := ColorRect.new()
    layer.add_child(rect)
    rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var material := ShaderMaterial.new()
    material.shader = SHADER
    rect.material = material
    rect.visible = false
    return rect

func _apply(rect: ColorRect, tick: int, index: int) -> void:
    rect.visible = level > 0
    rect.material.set_shader_parameter("strength", LEVELS[level])
    rect.material.set_shader_parameter("sample_id", float((tick % 8192)*4 + index))

func _sync_preview() -> void:
    if lane.is_empty():
        live_filter.hide()
    else:
        _apply(live_filter, frame_id if peer else int(Time.get_ticks_msec()/125.0), LANES.find(lane))

func show_camera(camera: Camera3D) -> void:
    lane = camera.name if LANES.has(str(camera.name)) else ""
    _sync_preview()
    refreshed.emit()

func invalidate() -> void:
    revision += 1
    results.clear()
    _sync_preview()
    refreshed.emit()

func noise_next() -> void:
    level = (level + 1) % LEVELS.size()
    invalidate()

func start_lampiu() -> void:
    if not server.is_listening() or peer:
        return
    if process_id > 0 and OS.is_process_running(process_id):
        status = "Menunggu GUI Lampiu"
    else:
        var python := ProjectSettings.globalize_path("res://integrasi/.venv/Scripts/pythonw.exe")
        var script := ProjectSettings.globalize_path("res://integrasi/Lampiu/GUI/smart_traffic_jogja.py")
        if FileAccess.file_exists(python) and FileAccess.file_exists(script):
            process_id = OS.create_process(python, [script, "--godot"])
        status = "Memuat YOLO…" if process_id > 0 else "Buka Lampiu --godot"
    refreshed.emit()

func _make_targets() -> void:
    for key in LANES:
        var vp := SubViewport.new()
        vp.size = SIZE
        vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
        vp.world_3d = get_viewport().world_3d
        add_child(vp)
        var cam := Camera3D.new()
        vp.add_child(cam)
        cam.make_current()
        filters[key] = _filter(vp)
        targets[key] = vp

func _append_block(message: PackedByteArray, data: PackedByteArray) -> void:
    var n := data.size()
    message.append_array(PackedByteArray([n>>24, (n>>16)&255, (n>>8)&255, n&255]))
    message.append_array(data)

func _capture() -> void:
    if targets.is_empty():
        _make_targets()
    requested = false
    capturing = true
    var client := peer
    last_batch = Time.get_ticks_msec()
    frame_id += 1
    var meta := {"version":1, "lanes":LANES, "frame":frame_id, "revision":revision, "noise":level}
    if snapshot.is_valid():
        meta["signal"] = snapshot.call()
    for key in LANES:
        var vp: SubViewport = targets[key]
        var cam := vp.get_camera_3d()
        var origin: Camera3D = cameras[key]
        cam.global_transform = origin.global_transform
        cam.fov = origin.fov
        cam.near = origin.near
        cam.far = origin.far
        _apply(filters[key], frame_id, LANES.find(key))
        vp.render_target_update_mode = SubViewport.UPDATE_ONCE
    _sync_preview()
    await RenderingServer.frame_post_draw
    capturing = false
    if client != peer or not peer:
        return
    var packet := PackedByteArray()
    _append_block(packet, JSON.stringify(meta).to_utf8_buffer())
    for key in LANES:
        var image: Image = targets[key].get_texture().get_image()
        _append_block(packet, image.save_jpg_to_buffer(.93))
    output = packet

func _message(line: String) -> bool:
    var msg = JSON.parse_string(line)
    if not msg is Dictionary:
        return false
    if msg.get("get") == 1:
        if requested or capturing or not output.is_empty():
            return false
        requested = true
        return true
    if msg.get("frame") != frame_id or not msg.get("results") is Dictionary:
        return false
    if msg.get("revision") != revision:
        return true
    for key in LANES:
        var info = msg.results.get(key)
        if not info is Dictionary or not info.get("boxes") is Array or info.boxes.size() > 100:
            return false
        if not info.get("count") is float or not info.get("pcu") is float:
            return false
        if info.has("green") and (not info.green is float or info.green < 10 or info.green > 40 or info.green != floor(info.green)):
            return false
        for b in info.boxes:
            if not b is Array or b.size() != 6 or not b[4] is String or b[4].length() > 32:
                return false
            for i in [0,1,2,3,5]:
                if not b[i] is float or not is_finite(b[i]) or abs(b[i]) > 640:
                    return false
    result_frame = frame_id
    results = msg.results
    last_result = Time.get_ticks_msec()
    status = "Lampiu aktif"
    refreshed.emit()
    return true

func _disconnect_client() -> void:
    if peer:
        peer.disconnect_from_host()
    peer = null
    input.clear()
    output.clear()
    requested = false
    status = "Lampiu terputus"
    invalidate()

func _process(_delta: float) -> void:
    var now := Time.get_ticks_msec()
    if server.is_connection_available():
        var conn := server.take_connection()
        if peer:
            conn.disconnect_from_host()
        else:
            peer = conn
            peer.set_no_delay(true)
            last_io = now
            status = "Inferensi…"
            refreshed.emit()
    if not peer:
        if process_id > 0 and not OS.is_process_running(process_id):
            process_id = -1
            status = "Lampiu siap"
            refreshed.emit()
        if not lane.is_empty() and level:
            _sync_preview()
        return
    peer.poll()
    if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or now-last_io > 15000:
        _disconnect_client()
        return
    if not results.is_empty() and now-last_result > 4000:
        results.clear()
        status = "Menunggu hasil…"
        refreshed.emit()
    var available := peer.get_available_bytes()
    if available > 0:
        if available + input.size() > MAX_LINE:
            _disconnect_client()
            return
        var part := peer.get_partial_data(available)
        if part[0] != OK:
            _disconnect_client()
            return
        input.append_array(part[1])
        last_io = now
        var end := input.find(10)
        while end >= 0:
            if not _message(input.slice(0,end).get_string_from_utf8()):
                _disconnect_client()
                return
            input = input.slice(end+1)
            end = input.find(10)
    if not output.is_empty():
        var sent := peer.put_partial_data(output)
        if sent[0] != OK:
            _disconnect_client()
            return
        output = output.slice(sent[1])
    if requested and not capturing and now-last_batch >= PERIOD_MS:
        _capture()

func _exit_tree() -> void:
    if peer:
        peer.disconnect_from_host()
    server.stop()
