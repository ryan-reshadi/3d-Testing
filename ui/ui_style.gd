class_name UIStyle
extends RefCounted
## One visual language for every screen: dark industrial panels, cyan trim.

const BG := Color(0.035, 0.045, 0.06)
const PANEL := Color(0.06, 0.075, 0.095, 0.95)
const PANEL_SOFT := Color(0.09, 0.11, 0.14, 0.85)
const TEXT := Color(0.88, 0.92, 0.96)
const DIM := Color(0.55, 0.63, 0.72)
const ACCENT := Color(0.2, 0.85, 1.0)
const ACCENT_WARM := Color(1.0, 0.55, 0.2)
const WARN := Color(1.0, 0.42, 0.3)
const TEAM := [Color(0.28, 0.62, 1.0), Color(1.0, 0.42, 0.28)]


static func font() -> Font:
	return ThemeDB.fallback_font


static func panel_box(alpha: float = 1.0, accent: bool = false) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(PANEL.r, PANEL.g, PANEL.b, PANEL.a * alpha)
	sb.border_color = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.35 if not accent else 0.8)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	return sb


static func button_box(fill: Color, border: Color, h_pad: int = 16) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	sb.content_margin_left = h_pad
	sb.content_margin_right = h_pad
	sb.content_margin_top = 9
	sb.content_margin_bottom = 9
	return sb


static func style_button(b: Button, accent: bool = false, h_pad: int = 16) -> void:
	var base := Color(0.1, 0.13, 0.17, 0.95)
	var border := Color(0.25, 0.5, 0.65, 0.55)
	if accent:
		base = Color(0.08, 0.2, 0.28, 0.95)
		border = ACCENT
	b.set_meta("h_pad", h_pad)
	b.add_theme_stylebox_override("normal", button_box(base, border, h_pad))
	b.add_theme_stylebox_override("hover", button_box(base.lightened(0.12), ACCENT, h_pad))
	b.add_theme_stylebox_override("pressed", button_box(base.darkened(0.2), ACCENT, h_pad))
	b.add_theme_stylebox_override("focus", button_box(Color(0, 0, 0, 0), ACCENT, h_pad))
	b.add_theme_stylebox_override("disabled", button_box(base.darkened(0.35), Color(0.2, 0.25, 0.3), h_pad))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(0.4, 0.45, 0.5))
	b.add_theme_font_size_override("font_size", 15)


static func make_button(text: String, accent: bool = false, h_pad: int = 16) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	# A label longer than the button is cut with an ellipsis instead of running past
	# the border, so no row can spill into its neighbour. Clipping also removes the
	# text from the minimum size, so the width is restored from the measured string.
	b.clip_text = true
	style_button(b, accent, h_pad)
	b.custom_minimum_size = Vector2(text_width(text, 15) + float(h_pad * 2) + 4.0, 0)
	return b


static func make_label(text: String, size_px: int = 14, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", color)
	return l


## Label that reflows inside its column instead of running past the panel edge.
static func make_wrapped_label(text: String, size_px: int = 13, color: Color = TEXT) -> Label:
	var l := make_label(text, size_px, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


## Rendered width of a string in the shared font, for laying out hand-drawn HUD boxes.
static func text_width(text: String, size_px: int) -> float:
	return font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x


static func make_title(text: String, size_px: int = 42) -> Label:
	var l := make_label(text, size_px, TEXT)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("outline_size", 6)
	return l


static func make_panel(alpha: float = 1.0, accent: bool = false) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", panel_box(alpha, accent))
	return p


static func separator() -> HSeparator:
	var s := HSeparator.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.3, 0.6, 0.75, 0.25)
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	s.add_theme_stylebox_override("separator", sb)
	return s
