package auth

import (
	"errors"
	"testing"
)

func TestNewWrapper(t *testing.T) {
	if w := NewWrapper("/data/repositories/", "ssssss", 8806); w == nil {
		t.Fatal("NewWrapper returned nil")
	}
}

func TestSanitize(t *testing.T) {
	w := NewWrapper("/data/repositories/", "ssssss", 8806)

	var tests = []struct {
		input error
		want  string
	}{
		{errors.New("This is a normal error"), "[session-ssssss] This is a normal error"},
		{errors.New("Repo path is /data/repositories/sura.git"), "[session-ssssss] Repo path is #{REPO-PATH}/sura.git"},
		{errors.New("Storage server is 172.16.5.240:8806"), "[session-ssssss] Storage server is #{REPO-SERVER}"},
	}

	for _, test := range tests {
		if out := w.Sanitize(test.input); out != test.want {
			t.Errorf("Sanitize: want %q, got %q", test.want, out)
		}
	}
}
