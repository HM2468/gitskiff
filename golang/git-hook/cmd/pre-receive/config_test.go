package main

import (
	"fmt"
	"os"
	"testing"
)

func TestPreReceiveRejectsUnboundedOrTooShortAuthTimeout(t *testing.T) {
	for _, tc := range []struct {
		timeout string
		valid   bool
	}{
		{"", false}, {"0s", false}, {"-1s", false}, {"999ms", false},
		{"1s", true}, {"10s", true},
	} {
		t.Run(fmt.Sprintf("timeout=%q", tc.timeout), func(t *testing.T) {
			file, err := os.CreateTemp("", "pre-receive-config-*.yml")
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { _ = os.Remove(file.Name()) })
			body := "app:\n  auth_server: http://127.0.0.1\n  internal_token: test-only-token\n"
			if tc.timeout != "" {
				body += "  auth_timeout: " + tc.timeout + "\n"
			}
			if _, err := file.WriteString(body); err != nil {
				t.Fatal(err)
			}
			if err := file.Close(); err != nil {
				t.Fatal(err)
			}
			original := CONFIG_PATH
			CONFIG_PATH = file.Name()
			t.Cleanup(func() { CONFIG_PATH = original })
			config := NewConfig()
			if err := config.Init(); (err == nil) != tc.valid {
				t.Fatalf("valid=%t error=%v", tc.valid, err)
			}
		})
	}
}
