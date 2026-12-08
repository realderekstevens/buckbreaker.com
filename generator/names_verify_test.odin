package generator

// Benchmark C2 (DESIGN.md, "Companies benchmark"): `generator verify --names` finds company-like
// phrases in article text.

import "core:mem/virtual"
import "core:testing"

@(test)
test_company_phrases :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	expect_phrases :: proc(t: ^testing.T, line: string, want: []string) {
		got := company_phrases(line)
		testing.expectf(t, len(got) == len(want), "%q: got %v, want %v", line, got, want)
		if len(got) != len(want) do return
		for w, i in want do testing.expectf(t, got[i] == w, "%q: got %q, want %q", line, got[i], w)
	}
	expect_phrases(t, "Shares of the United States Steel Corporation fell.", {"United States Steel Corporation"})
	expect_phrases(t, "The Guaranty Trust Company and J. P. Morgan & Co. met.", {"Guaranty Trust Company", "J. P. Morgan & Co."})
	expect_phrases(t, "at the offices of the National City Bank of New York, where", {"National City Bank of New York"})
	expect_phrases(t, "a statement by Merrill, Lynch & Co. said", {"Merrill, Lynch & Co."})
	expect_phrases(t, "Yesterday the company said its bank was sound.", {})
	expect_phrases(t, "The Company declined to comment.", {})
	expect_phrases(t, "In Chase National Bank circles", {"Chase National Bank"})
	expect_phrases(t, "the Bank of England raised its rate", {"Bank of England"})
	expect_phrases(t, "E. I. du Pont de Nemours & Co. reported", {"E. I. du Pont de Nemours & Co."})
	expect_phrases(t, "Mr. Smith, president of the Pennsylvania Railroad.", {"Pennsylvania Railroad"})
	expect_phrases(t, "said Thomas W. Lamont of J. P. Morgan & Co. yesterday", {"J. P. Morgan & Co."})
	expect_phrases(t, "Member houses of the Association of Bank Stock Dealers", {})
	expect_phrases(t, "the Continental Illinois Bank and Trust Company of Chicago", {"Continental Illinois Bank and Trust Company of Chicago"})
	testing.expect_value(t, len(body_company_phrases("BANKERS MEET AT MORGAN & CO.")), 0)
	testing.expect_value(t, len(body_company_phrases("**Brought Peace Between Capital and Street-Car Unions—Had Bank and Taxicab Interests.**")), 0)
}

@(test)
test_body_company_phrases_skip_tables :: proc(t: ^testing.T) {
	arena: virtual.Arena
	if err := virtual.arena_init_growing(&arena); err != nil do testing.fail_now(t, "out of memory")
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	body := "Text about Radio Corporation of America.\n\n| Stock | Sales |\n|---|---|\n| Gen. Motors Corp. | 100 |\n"
	ps := body_company_phrases(body)
	testing.expect_value(t, len(ps), 1)
	if len(ps) == 1 {
		testing.expect_value(t, ps[0].text, "Radio Corporation of America")
		testing.expect_value(t, ps[0].line, 1)
	}
}
