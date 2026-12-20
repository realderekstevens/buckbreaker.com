package generator

// Article decks: the bold paragraphs that open a story become one centred deck, all-capitals
// banks marked "caps"; later bold-only paragraphs become subheads; mixed paragraphs are left alone.

import "core:testing"

import "../archive"

@(test)
test_style_decks :: proc(t: ^testing.T) {
	md := "**Inventor Visits Menlo Park.**\n\n**GREETED BY FORD & FAMILY**\n\n*Special to The New York Times.*\n\nDETROIT, Oct. 19.—Text with **bold** inside.\n\n**Party Visits Old Laboratory.**\n\nMore text."
	got := style_decks(archive.markdown_to_html(md))
	want := `<div class="deck"><p>Inventor Visits Menlo Park.</p><p class="caps">GREETED BY FORD &amp; FAMILY</p></div>` + "\n" +
		"<p><em>Special to The New York Times.</em></p>\n" +
		"<p>DETROIT, Oct. 19.—Text with <strong>bold</strong> inside.</p>\n" +
		`<p class="sub">Party Visits Old Laboratory.</p>` + "\n" +
		"<p>More text.</p>\n"
	testing.expect_value(t, got, want)

	// No deck: the body is unchanged.
	plain := archive.markdown_to_html("Just text.\n\nMore.")
	testing.expect_value(t, style_decks(plain), plain)
}
