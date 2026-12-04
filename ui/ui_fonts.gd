class_name UiFonts
extends RefCounted
## Shared fonts. A system monospace for now; M5 bundles a proper font file
## so the look is identical on every machine.

static var _mono: SystemFont


static func mono() -> Font:
	if _mono == null:
		_mono = SystemFont.new()
		_mono.font_names = PackedStringArray(["JetBrains Mono", "Consolas", "Menlo", "DejaVu Sans Mono", "Liberation Mono", "monospace"])
	return _mono
