package generator

// verify --names: company names in article text that no names.toml entry covers.
//
//   generator verify --names [<article.md> ...]      default: every article
//
// In every text line (table rows are left out) it finds phrases that look like a company or bank:
// capitalised words ending in an anchor word (Company, Corporation, Corp., Co., Inc., Bank, Trust,
// Railroad, Railway, Companies), with "of <Name>" after the anchor taken in ("National City Bank
// of New York"). A phrase is covered when any printed form in names.toml occurs in it as whole
// words. Lines in capitals or title case (headline decks) are skipped. Uncovered phrases are listed once each, most frequent first, with every place they occur.
// Fails if any is left. Benchmark C (DESIGN.md, "Companies benchmark").

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

import "../archive"

Company_Phrase :: struct {
	text: string,
	line: int, // line in the body, from 1
}

COMPANY_ANCHORS :: [?]string {
	"Company",
	"Companies",
	"Corporation",
	"Corp.",
	"Co.",
	"Inc.",
	"Incorporated",
	"Bank",
	"Trust",
	"Railroad",
	"Railway",
}

// Capitalised words that start a sentence or a clause, not a name.
PHRASE_LEADERS :: [?]string {
	"The", "A", "An", "In", "At", "Of", "For", "By", "From", "To", "With", "And", "But", "When",
	"While", "After", "Before", "As", "On", "Its", "His", "Her", "Their", "That", "This", "Yesterday",
	"Today", "Both", "Mr.", "Mrs.", "Former", "President", "Chairman", "Director", "Officials",
}

// Words that may sit inside a name in lower case: "Bank of United States", "du Pont de Nemours".
PHRASE_JOINERS :: [?]string{"&", "and", "of", "de", "du", "la", "von", "van"}

is_company_anchor :: proc(word: string) -> bool {
	for a in COMPANY_ANCHORS {
		if word == a do return true
		if strings.to_upper(a, context.temp_allocator) == word do return true // headlines in capitals
	}
	return false
}

is_legal_ending :: proc(word: string) -> bool {
	switch strings.to_lower(word, context.temp_allocator) {
	case "company", "companies", "corporation", "corp.", "co.", "inc.", "incorporated":
		return true
	}
	return false
}

starts_upper :: proc(word: string) -> bool {
	if word == "" do return false
	r, _ := utf8.decode_rune_in_string(word)
	return unicode.is_upper(r) || (r >= '0' && r <= '9')
}

is_joiner :: proc(word: string) -> bool {
	for j in PHRASE_JOINERS do if word == j do return true
	return false
}

is_leader :: proc(word: string) -> bool {
	for l in PHRASE_LEADERS do if word == l || strings.to_upper(l, context.temp_allocator) == word do return true
	return false
}

// A word with its trailing punctuation removed, keeping the full stop of an abbreviation
// ("Co.", "Inc.", "J.", "Bros.").
bare_word :: proc(tok: string) -> (word: string, ends_clause: bool) {
	w := strings.trim_left(tok, "\"'(*_“‘")
	trail := strings.trim_right(w, ",;:)\"'*_”’!?")
	ends_clause = len(trail) < len(w)
	w = trail
	if strings.has_suffix(w, ".") {
		core := w[:len(w) - 1]
		abbrev := is_company_anchor(w) || len(core) == 1 || core == "Bros" || core == "Mfg" || core == "St" || core == "Ry" || core == "R. R" || core == "Mr" || core == "Mrs" || core == "Dr"
		if !abbrev {
			w = core
			ends_clause = true
		}
	}
	return w, ends_clause
}

// Company-like phrases in one line of text.
company_phrases :: proc(line: string) -> []string {
	out := make([dynamic]string)
	toks := strings.fields(line, context.temp_allocator)
	words := make([]string, len(toks), context.temp_allocator)
	ends := make([]bool, len(toks), context.temp_allocator)
	for t, i in toks do words[i], ends[i] = bare_word(t)

	i := 0
	for i < len(words) {
		if !is_company_anchor(words[i]) {
			i += 1
			continue
		}
		// "Bank Stock Dealers": a capitalised word after the anchor means the anchor is not the
		// end of a name (unless it is another anchor: "Trust Company").
		if !ends[i] && i + 1 < len(words) && starts_upper(words[i + 1]) && !is_company_anchor(words[i + 1]) {
			i += 1
			continue
		}
		// Back over capitalised words and joiners, stopping at a clause end ("Smith, the ...").
		start := i
		for j := i - 1; j >= 0; j -= 1 {
			if ends[j] {
				// "Merrill, Lynch & Co.": a comma inside a firm name, when "&" or "and" follows.
				inside := false
				for k in j + 1 ..< i do if words[k] == "&" || words[k] == "and" do inside = true
				if !(inside && strings.has_suffix(toks[j], ",") && starts_upper(words[j])) do break
			}
			w := words[j]
			// "Guaranty Trust Company and J. P. Morgan & Co.": a joiner after a legal ending
			// separates two names ("Bank and Trust Company" stays one).
			if is_joiner(w) && j > 0 && is_legal_ending(words[j - 1]) do break
			if is_leader(w) do break
			// "Thomas W. Lamont of J. P. Morgan & Co.": going back, "of" joins only after an
			// anchor ("Bank of Manhattan Company").
			if (w == "of" || w == "OF") && j > 0 && !is_company_anchor(words[j - 1]) do break
			if starts_upper(w) || is_company_anchor(w) {
				start = j
			} else if is_joiner(w) && j > 0 && (starts_upper(words[j - 1]) || words[j - 1] == "&") {
				start = j
			} else {
				break
			}
		}
		// Joiners and sentence words do not start a name.
		for start < i && (is_joiner(words[start]) || is_leader(words[start])) do start += 1
		// Forward: more anchors ("Trust Company"), then "of <Capitalised ...>".
		end := i
		for !ends[end] && end + 1 < len(words) && is_company_anchor(words[end + 1]) do end += 1
		// "Bank and Trust Company", "Trust and Savings Bank": the name goes on to a later anchor.
		if !ends[end] && !is_legal_ending(words[end]) && end + 2 < len(words) && (words[end + 1] == "and" || words[end + 1] == "&") {
			later := false
			for k := end + 2; k < len(words) && starts_upper(words[k]); k += 1 {
				if is_company_anchor(words[k]) {
					later = true
					break
				}
				if ends[k] do break
			}
			if later {
				i = end + 1
				continue
			}
		}
		if !ends[end] && end + 2 < len(words) && (words[end + 1] == "of" || words[end + 1] == "OF") && starts_upper(words[end + 2]) {
			end += 2
			for !ends[end] && end + 1 < len(words) && (starts_upper(words[end + 1]) || (words[end + 1] == "&" && end + 2 < len(words))) do end += 1
		}
		// A name needs a capitalised word that is not an anchor.
		named := false
		for k in start ..= end do if starts_upper(words[k]) && !is_company_anchor(words[k]) && !is_leader(words[k]) do named = true
		if named {
			parts := make([]string, end - start + 1, context.temp_allocator)
			for k in start ..= end {
				parts[k - start] = words[k]
				if k < end && strings.has_suffix(toks[k], ",") do parts[k - start] = strings.concatenate({words[k], ","}, context.temp_allocator)
			}
			append(&out, strings.join(parts, " "))
		}
		i = end + 1
	}
	return out[:]
}

// Company phrases in an article body, skipping table rows.
body_company_phrases :: proc(body: string) -> []Company_Phrase {
	out := make([dynamic]Company_Phrase)
	for line, i in strings.split_lines(body, context.temp_allocator) {
		l := strings.trim_space(line)
		if l == "" || strings.has_prefix(l, "|") || !has_lower(l) || is_title_case(l) do continue
		for p in company_phrases(l) do append(&out, Company_Phrase{p, i + 1})
	}
	return out[:]
}

// Lines in capitals (headline decks) are left out: every word is capitalised, so a name
// cannot be told from the words around it.
has_lower :: proc(s: string) -> bool {
	for r in s do if unicode.is_lower(r) do return true
	return false
}

// Headline decks in title case ("Brought Peace Between Capital and Street-Car Unions"): four or
// more words of four letters or longer, nearly all capitalised.
is_title_case :: proc(line: string) -> bool {
	long, upper := 0, 0
	for tok in strings.fields(line, context.temp_allocator) {
		w, _ := bare_word(tok)
		w = strings.trim_left(w, "*_")
		if utf8.rune_count_in_string(w) < 4 do continue
		long += 1
		if starts_upper(w) do upper += 1
	}
	return long >= 4 && f64(upper) >= 0.85 * f64(long)
}

phrase_covered :: proc(names: map[string]^Name, phrase: string) -> bool {
	for _, n in names do for f in n.printed do if contains_word(phrase, f) do return true
	return false
}

verify_names :: proc(cfg: archive.Config, args: []string) -> bool {
	s := Site{}
	s.cfg = cfg
	if !load_names(&s) do return false
	root := join_path(cfg.root, "articles")
	files := make([dynamic]string)
	if len(args) == 0 {
		walk_md(root, "", &files)
	} else {
		for a in args {
			rel := a
			if i := strings.index(a, "articles/"); i >= 0 do rel = a[i + len("articles/"):]
			append(&files, rel)
		}
	}
	Seen :: struct {
		text:   string,
		places: [dynamic]string,
	}
	uncovered := make(map[string]^Seen)
	total, covered := 0, 0
	for rel in files {
		data, err := os.read_entire_file(join_path(root, rel), context.allocator)
		if err != nil {
			fmt.eprintfln("articles/%s: cannot read: %v", rel, err)
			return false
		}
		a, perr := archive.parse_article(rel, string(data))
		if perr != "" {
			fmt.eprintfln("articles/%s: %s", rel, perr)
			return false
		}
		text := string(data)
		body_at := strings.index(text, a.body)
		first_line := strings.count(text[:max(body_at, 0)], "\n")
		for p in body_company_phrases(a.body) {
			total += 1
			if phrase_covered(s.names, p.text) {
				covered += 1
				continue
			}
			e := uncovered[p.text]
			if e == nil {
				e = new(Seen)
				e.text = p.text
				uncovered[p.text] = e
			}
			append(&e.places, fmt.aprintf("articles/%s:%d", rel, first_line + p.line))
		}
	}
	list := make([dynamic]^Seen)
	for _, e in uncovered do append(&list, e)
	slice.sort_by(list[:], proc(a, b: ^Seen) -> bool {
		if len(a.places) != len(b.places) do return len(a.places) > len(b.places)
		return a.text < b.text
	})
	for e in list {
		fmt.printfln("%3d× %q", len(e.places), e.text)
		for pl in e.places do fmt.printfln("      %s", pl)
	}
	fmt.printfln("checked %s: %s, %d covered by names.toml, %s not covered", plural(len(files), "article", "articles"), plural(total, "company phrase", "company phrases"), covered, plural(len(list), "distinct phrase", "distinct phrases"))
	return len(list) == 0
}
