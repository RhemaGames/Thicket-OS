extends SceneTree
## Renders Rhema Games' Logo2.svg into these images: logo.png (Plymouth), grub.png (the boot menu), iso-efi.png and
## iso-bios.png (the installer's menus). godot --headless -s branding/render.gd -- Logo2.svg branding
func _init():
	var a = OS.get_cmdline_user_args()
	var src = Image.new()
	src.load_svg_from_buffer(FileAccess.get_file_as_bytes(a[0]), 3.0)
	var logo = src.get_region(src.get_used_rect())
	print("logo ", logo.get_size())
	var out = a[1]
	var l = logo.duplicate(); l.resize(800, int(800.0 * logo.get_height() / logo.get_width()), Image.INTERPOLATE_LANCZOS)
	l.save_png(out + "/logo.png")
	for spec in [["grub.png", 1920, 1080, 0.5, 0.42], ["iso-efi.png", 1920, 1080, 0.5, 0.30], ["iso-bios.png", 640, 480, 0.6, 0.30]]:
		var bg = Image.create_empty(spec[1], spec[2], false, Image.FORMAT_RGBA8)
		bg.fill(Color.BLACK)
		var w = int(spec[1] * spec[3]); var h = int(w * float(logo.get_height()) / logo.get_width())
		var r = logo.duplicate(); r.resize(w, h, Image.INTERPOLATE_LANCZOS)
		bg.blend_rect(r, Rect2i(Vector2i.ZERO, r.get_size()), Vector2i((spec[1] - w) / 2, int(spec[2] * spec[4]) - h / 2))
		bg.convert(Image.FORMAT_RGB8)
		bg.save_png(out + "/" + spec[0])
		print(spec[0], " ", bg.get_size())
	quit()
