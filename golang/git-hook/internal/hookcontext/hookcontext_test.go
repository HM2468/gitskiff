package hookcontext

import (
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"testing"
)

type failingReader struct{ err error }

func TestDuplicateReferencesAreRejected(t *testing.T) {
	line := fmt.Sprintf("%s %s refs/heads/main\n", ZERO_OID, strings.Repeat("a", 40))
	if err := NewHookContext().formatRefs(strings.NewReader(line + line)); err == nil {
		t.Fatal("duplicate ref silently replaced the earlier change")
	}
}

func (r failingReader) Read([]byte) (int, error) { return 0, r.err }

func TestScannerReadFailurePropagates(t *testing.T) {
	failure := errors.New("interrupted reference input")
	line := fmt.Sprintf("%s %s refs/heads/main\n", ZERO_OID, strings.Repeat("a", 40))
	ctx := NewHookContext()
	err := ctx.formatRefs(io.MultiReader(strings.NewReader(line), failingReader{failure}))
	if !errors.Is(err, failure) {
		t.Fatalf("read failure was lost: %v", err)
	}
}

func TestScannerOversizedLineFailsInsteadOfReturningPartialSuccess(t *testing.T) {
	ctx := NewHookContext()
	if err := ctx.formatRefs(strings.NewReader(strings.Repeat("x", 128*1024))); err == nil {
		t.Fatal("oversized input was silently accepted")
	}
}

func TestCompleteReferenceInputHasNoCountLimit(t *testing.T) {
	var input strings.Builder
	for i := range 1482 {
		fmt.Fprintf(&input, "%s %s refs/heads/branch-%d\n", ZERO_OID, strings.Repeat("a", 40), i)
		fmt.Fprintf(&input, "%s %s refs/keep-around/object-%d\n", ZERO_OID, strings.Repeat("b", 40), i)
	}
	ctx := NewHookContext()
	if err := ctx.formatRefs(strings.NewReader(input.String())); err != nil {
		t.Fatal(err)
	}
	if len(ctx.Branches()) != 1482 || len(ctx.RefMap) != 2964 || ctx.totalRefCount != 2964 {
		t.Fatalf("truncated input: branches=%d refs=%d lines=%d", len(ctx.Branches()), len(ctx.RefMap), ctx.totalRefCount)
	}
}

func TestPushChecksDefaultEnabledAndOnlyExplicitlyDisabled(t *testing.T) {
	t.Setenv("GL_ID", "user-1")
	t.Setenv("GL_PWN", "alice/demo")
	for _, tc := range []struct {
		value   string
		present bool
		enabled bool
		valid   bool
	}{
		{"", false, true, true},
		{"true", true, true, true},
		{"1", true, true, true},
		{"Yes", true, true, true},
		{"TRUE", true, true, true},
		{"false", true, false, true},
		{"0", true, false, true},
		{"No", true, false, true},
		{"", true, true, false},
		{"typo", true, true, false},
	} {
		t.Run(fmt.Sprintf("value=%q,present=%t", tc.value, tc.present), func(t *testing.T) {
			t.Setenv("ENABLE_PUSH_CHECKS", tc.value)
			if !tc.present {
				if err := os.Unsetenv("ENABLE_PUSH_CHECKS"); err != nil {
					t.Fatal(err)
				}
			}
			ctx := NewHookContext()
			err := ctx.formatFromEnv()
			if (err == nil) != tc.valid || ctx.PushChecks != tc.enabled {
				t.Fatalf("checks=%t error=%v", ctx.PushChecks, err)
			}
		})
	}
}
