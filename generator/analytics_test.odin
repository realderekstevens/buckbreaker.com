package generator

// The Google Analytics snippet in every page head must come out as valid JavaScript.
// It once went through a format string, which read `{...}` as a placeholder and wrote
// `function gtag()%!(MISSING CLOSE BRACE)ataLayer...`: a syntax error, so no page view was sent.

import "core:mem/virtual"
import "core:strings"
import "core:testing"

@(test)
test_analytics_snippet :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	s: Site
	s.cfg.site_title = "BuckBreaker"
	s.cfg.base_url = "https://example.com"
	s.cfg.analytics = "G-TEST1234"
	b := strings.builder_make()
	open_page(&s, &b, Page_Head{title = "Test", url = "/"})
	html := strings.to_string(b)

	testing.expect(t, strings.contains(html, `<script async src="https://www.googletagmanager.com/gtag/js?id=G-TEST1234"></script>`), "gtag loader missing")
	testing.expect(t, strings.contains(html, `<script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments);}gtag('js',new Date());gtag('config','G-TEST1234');</script>`), "gtag inline snippet garbled")
	testing.expect(t, !strings.contains(html, "%!"), "format error marker in the page head")

	// No ID, no analytics at all.
	s.cfg.analytics = ""
	b2 := strings.builder_make()
	open_page(&s, &b2, Page_Head{title = "Test", url = "/"})
	testing.expect(t, !strings.contains(strings.to_string(b2), "googletagmanager"), "analytics written without an ID")
}
