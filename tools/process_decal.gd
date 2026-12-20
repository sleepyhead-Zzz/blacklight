extends SceneTree

## Headless image processor for Slice 1.5 crater decal:
## converts crater_raw.png into alpha-feathered crater_decal_albedo.png (RGBA8)
## and a 3x3 Sobel crater_decal_normal.png (RGB8).

const RAW_PATH := "res://assets/textures/custom/crater_raw.png"
const OUT_ALBEDO_PATH := "res://assets/textures/custom/crater_decal_albedo.png"
const OUT_NORMAL_PATH := "res://assets/textures/custom/crater_decal_normal.png"
const TARGET_SIZE := 512


func _init() -> void:
	var raw_abs := ProjectSettings.globalize_path(RAW_PATH)
	var src := Image.new()
	var err := src.load(raw_abs)
	if err != OK or src.is_empty():
		printerr("process_decal: failed to load '%s' (err=%d)" % [raw_abs, err])
		quit(1)
		return

	src.convert(Image.FORMAT_RGBA8)
	if src.get_width() != TARGET_SIZE or src.get_height() != TARGET_SIZE:
		src.resize(TARGET_SIZE, TARGET_SIZE, Image.INTERPOLATE_LANCZOS)

	var w := src.get_width()
	var h := src.get_height()

	# Estimate outer corner background luminance for contrast extraction.
	var border_luma := 0.0
	var border_samples := 0
	for by in [4, 8, h - 9, h - 5]:
		for bx in [4, 8, w - 9, w - 5]:
			border_luma += _luma(src.get_pixel(bx, by))
			border_samples += 1
	border_luma /= maxf(float(border_samples), 1.0)

	var albedo := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var heights := PackedFloat32Array()
	heights.resize(w * h)

	for y in range(h):
		var ny := (float(y) / float(h - 1)) * 2.0 - 1.0
		for x in range(w):
			var nx := (float(x) / float(w - 1)) * 2.0 - 1.0
			var r := sqrt(nx * nx + ny * ny)
			var p := src.get_pixel(x, y)
			var lum := _luma(p)
			var contrast := absf(lum - border_luma)

			# Outer radial mask fades cleanly to 0 before the square edge (no rectangular border).
			var radial_fade := 1.0 - _smoothstep(0.62, 0.94, r)
			var inner_core := 1.0 - _smoothstep(0.08, 0.42, r)
			var crack_presence := clampf(contrast * 4.2, 0.0, 1.0)
			var alpha := clampf(maxf(inner_core * 0.96, crack_presence * 0.92) * radial_fade, 0.0, 1.0)
			if r >= 0.95:
				alpha = 0.0

			# Darken char core subtly & tint cracks cool slate-charcoal so they seat on wet asphalt.
			var darken := lerpf(0.88, 0.24, inner_core)
			var out_r := clampf(p.r * darken * 0.85 + 0.02, 0.0, 1.0)
			var out_g := clampf(p.g * darken * 0.85 + 0.02, 0.0, 1.0)
			var out_b := clampf(p.b * darken * 0.92 + 0.025, 0.0, 1.0)
			albedo.set_pixel(x, y, Color(out_r, out_g, out_b, alpha))

			# Height field for Sobel normal: bright rims raised, dark cracks/core depressed.
			var pit := -inner_core * 0.45
			heights[y * w + x] = (lum * 0.9 + pit) * radial_fade

	var normal := Image.create(w, h, false, Image.FORMAT_RGB8)
	var strength := 5.2
	for y in range(h):
		for x in range(w):
			var xm := maxi(x - 1, 0)
			var xp := mini(x + 1, w - 1)
			var ym := maxi(y - 1, 0)
			var yp := mini(y + 1, h - 1)

			var tl := heights[ym * w + xm]
			var tc := heights[ym * w + x]
			var tr := heights[ym * w + xp]
			var ml := heights[y * w + xm]
			var mr := heights[y * w + xp]
			var bl := heights[yp * w + xm]
			var bc := heights[yp * w + x]
			var br := heights[yp * w + xp]

			var dx := (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl)
			var dy := (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr)
			var n := Vector3(-dx * strength, dy * strength, 1.0).normalized()
			normal.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, 1.0))

	var out_a := ProjectSettings.globalize_path(OUT_ALBEDO_PATH)
	var out_n := ProjectSettings.globalize_path(OUT_NORMAL_PATH)
	if albedo.save_png(out_a) != OK:
		printerr("process_decal: failed to save albedo '%s'" % out_a)
		quit(1)
		return
	if normal.save_png(out_n) != OK:
		printerr("process_decal: failed to save normal '%s'" % out_n)
		quit(1)
		return

	print("process_decal: generated %s and %s (%dx%d)" % [OUT_ALBEDO_PATH, OUT_NORMAL_PATH, w, h])
	quit(0)


func _luma(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
