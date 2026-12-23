extends RefCounted
## The credits page of the settings screen: who and what made the game, and the licenses its parts come under.
## (Where each asset came from is kept in ASSET_SOURCES.md, which is not shipped; this page is the shipped copy.)

const Localization = preload("res://scripts/Localization.gd")
const UIKit = preload("res://scripts/ui/UIKit.gd")

## Each section: a heading and lines of [who / what, what they did / where from].
const SECTIONS := [
	{"title": "만든 사람들", "lines": [
		["박성록", "코딩, 총괄 (모둠장)"],
		["박준서", "비트 제작, 발표"],
		["강예찬", "밸런스 조정, 디자인"],
		["김민규", "캐릭터, 스킬 디자인"],
		["김도원", "디자인, 아이디어"],
	]},
	{"title": "Special Thanks", "lines": [["구준회", ""]]},
	{"title": "음악", "lines": [["전투 BGM, 승리·패배 음악", "박준서 (직접 제작한 비트)"]]},
	{"title": "개발 도구", "lines": [["코딩과 조사", "ChatGPT, Claude"]]},
	{"title": "글꼴", "lines": [
		["Black Han Sans", "© 2015 The Black Han Sans Project Authors · SIL Open Font License 1.1"],
		["Cinzel Decorative", "© 2012 Natanael Gama · SIL Open Font License 1.1"],
	]},
	{"title": "엔진", "lines": [
		["Godot Engine", "© 2014-present Godot Engine contributors, © 2007-2014 Juan Linietsky, Ariel Manzur · MIT License"],
		["godot-cpp", "© 2017-present Godot Engine contributors · MIT License (전투 엔진)"],
	]},
]

const FONT_NOTICES := [
	"Black Han Sans: Copyright 2015 The Black Han Sans Project Authors (https://github.com/zesstype/Black-Han-Sans)",
	"Cinzel Decorative: Copyright (c) 2012 Natanael Gama (info@ndiscovered.com), with Reserved Font Name 'Cinzel'",
]

const OFL_TEXT := """-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded, 
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
"""

## Fills `page` (a VBoxContainer under the settings screen's section heading).
static func build(page: VBoxContainer, version: String) -> void:
	var title := Label.new()
	title.name = "CreditsTitle"
	title.text = "KEEPFALL"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UIKit.display(title, 30, UIKit.GOLD)
	page.add_child(title)
	var version_label := Label.new()
	version_label.name = "CreditsVersion"
	version_label.text = "v%s" % version
	version_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	version_label.add_theme_color_override("font_color", UIKit.TEXT_DIM)
	version_label.add_theme_font_size_override("font_size", 14)
	page.add_child(version_label)
	for section in SECTIONS:
		var heading := Label.new()
		heading.text = Localization.text(String(section.title))
		heading.add_theme_color_override("font_color", UIKit.GOLD)
		heading.add_theme_font_size_override("font_size", 17)
		page.add_child(heading)
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 18)
		grid.add_theme_constant_override("v_separation", 4)
		page.add_child(grid)
		for line in section.lines:
			var what := Label.new()
			what.text = Localization.text(String(line[0]))
			what.custom_minimum_size.x = 170
			what.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
			what.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			grid.add_child(what)
			var who := Label.new()
			who.text = Localization.text(String(line[1]))
			who.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			who.add_theme_color_override("font_color", UIKit.TEXT)
			grid.add_child(who)
	var thanks := Label.new()
	thanks.text = Localization.text("플레이해 주셔서 고맙습니다!")
	thanks.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	thanks.add_theme_color_override("font_color", UIKit.GOLD)
	thanks.add_theme_font_size_override("font_size", 16)
	page.add_child(thanks)
	# The full license texts, shown on request (long: the engine's third-party parts are many).
	var toggle := Button.new()
	toggle.name = "CreditsLicensesButton"
	toggle.text = Localization.text("오픈소스 라이선스 전문 보기")
	UIKit.style_button(toggle, UIKit.EDGE, false, 15)
	page.add_child(toggle)
	var texts := Label.new()
	texts.name = "CreditsLicenses"
	texts.visible = false
	texts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	texts.add_theme_font_size_override("font_size", 12)
	texts.add_theme_color_override("font_color", UIKit.TEXT_MUTED)
	page.add_child(texts)
	toggle.pressed.connect(func():
		if texts.text.is_empty():
			texts.text = license_text()
		texts.visible = not texts.visible
		toggle.text = Localization.text("라이선스 전문 접기" if texts.visible else "오픈소스 라이선스 전문 보기"))

## Every license notice the game must carry: the fonts' (OFL), Godot's and godot-cpp's (MIT), and those of the
## third-party parts built into the engine, as the engine reports them.
static func license_text() -> String:
	var parts: PackedStringArray = []
	parts.append("== Fonts ==\n" + "\n".join(FONT_NOTICES) + "\n\n" + OFL_TEXT)
	parts.append("== Godot Engine ==\n" + Engine.get_license_text())
	parts.append("== godot-cpp ==\nCopyright (c) 2017-present Godot Engine contributors.\nCopyright (c) 2014-2017 Juan Linietsky, Ariel Manzur.\nLicensed under the MIT License (the same terms as Godot Engine above).")
	var components: PackedStringArray = []
	for component in Engine.get_copyright_info():
		for part in component.get("parts", []):
			components.append("%s: %s (%s)" % [component.get("name", ""), "; ".join(PackedStringArray(part.get("copyright", []))), part.get("license", "")])
	parts.append("== Third-party components in Godot Engine ==\n" + "\n".join(components))
	var licenses: Dictionary = Engine.get_license_info()
	for name in licenses:
		parts.append("== %s ==\n%s" % [name, licenses[name]])
	return "\n\n".join(parts)
