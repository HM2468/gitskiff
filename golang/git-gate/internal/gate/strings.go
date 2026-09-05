package gate

import "strings"

// StrCat concatenates strings without allocating an intermediate slice.
func StrCat(ss ...string) string {
	switch len(ss) {
	case 0:
		return ""
	case 1:
		return ss[0]
	case 2:
		return ss[0] + ss[1]
	}
	var b strings.Builder
	for _, s := range ss {
		b.WriteString(s)
	}
	return b.String()
}

// ByteCat concatenates strings into a byte slice.
func ByteCat(ss ...string) []byte {
	return []byte(StrCat(ss...))
}

// StrSplitSkipEmpty splits s by sep, skips empty fields, and returns
// at most n non-empty results. If n <= 0 all non-empty fields are
// returned.
func StrSplitSkipEmpty(s string, sep byte, n int) []string {
	var out []string
	for {
		i := strings.IndexByte(s, sep)
		var part string
		if i < 0 {
			part = s
			s = ""
		} else {
			part = s[:i]
			s = s[i+1:]
		}
		if part != "" {
			out = append(out, part)
			if n > 0 && len(out) == n {
				break
			}
		}
		if i < 0 {
			break
		}
	}
	return out
}
