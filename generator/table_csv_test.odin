package generator

// CSV downloads under article tables: printed cells become spreadsheet values.

import "core:testing"

@(test)
test_csv_value :: proc(t: ^testing.T) {
	check :: proc(t: ^testing.T, printed, want: string, want_unsure := false) {
		v, u := csv_value(printed)
		testing.expectf(t, v == want && u == want_unsure, "%q -> %q %v, want %q %v", printed, v, u, want, want_unsure)
	}
	check(t, "48½", "48.5")
	check(t, "-4¾", "-4.75")
	check(t, "+⅛", "0.125")
	check(t, "2 7/16", "2.4375")
	check(t, "2,200", "2200")
	check(t, "..", "")
	check(t, "87⅛[?]", "87.125", true)
	check(t, "13[?]", "13", true)
	check(t, "(6)", "(6)")
	check(t, "Abitibi Pow. & Paper", "Abitibi Pow. & Paper")
	check(t, "Nov. 15", "Nov. 15")

	tables := md_tables("Text.\n\n| Stock | Last | Sales |\n|---|--:|--:|\n| A | 1½ | 1,000 |\n| B | 2[?] | 300 |\n\n> | x | y |\n> |---|---|\n> | 1 | 2 |\n")
	testing.expect_value(t, len(tables), 2)
	if len(tables) == 2 {
		testing.expect_value(t, len(tables[0].rows), 2)
		testing.expect_value(t, table_csv(tables[0]), "Stock,Last,Sales,unsure\nA,1.5,1000,\nB,2,300,Last\n")
		testing.expect_value(t, len(tables[1].rows), 1)
	}
}
