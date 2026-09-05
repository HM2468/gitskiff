package logging

import (
	"context"
	"os"
	"runtime"
	"testing"
	"time"

	"github.com/sirupsen/logrus"
)

func newLog() *Slot {
	return &Slot{
		AccessPath: "/tmp/gitgate-test-access.log",
		ErrorPath:  "/tmp/gitgate-test-error.log",
		Format:     "text",
		MaxSize:    30,
		MaxAge:     30,
		StdLog:     false,
	}
}

func TestInit(t *testing.T) {
	log := newLog()

	if err := log.Init(); err != nil {
		t.Errorf("Init: %s", err.Error())
	}

	if log.accessLog == nil {
		t.Error("accessLog is nil")
	}

	if log.errorLog == nil {
		t.Error("errorLog is nil")
	}
}

func TestInitStdLog(t *testing.T) {
	log := newLog()
	log.StdLog = true

	if err := log.Init(); err != nil {
		t.Errorf("Init: %s", err.Error())
	}

	if log.accessLog.Out != os.Stdout {
		t.Fatal("access log not on stdout")
	}

	if log.errorLog.Out != os.Stdout {
		t.Fatal("error log not on stdout")
	}
}

func TestFilterMsg(t *testing.T) {
	var tests = []struct {
		input interface{}
		want  interface{}
	}{
		{",,,", ",,,"},
		{"sura", "sura"},
		{"", "-"},
		{0, 0},
		{12, 12},
	}

	for _, test := range tests {
		if out := filterMsg(test.input); out != test.want {
			t.Errorf("filterMsg: want %v, got %v", test.want, out)
		}
	}
}

func TestFastFormatter(t *testing.T) {
	format := &fastFormatter{
		TimestampFormat: ISO8601,
	}

	entry := &logrus.Entry{
		Logger: &logrus.Logger{
			Out:          os.Stdout,
			Hooks:        nil,
			Formatter:    nil,
			ReportCaller: true,
			Level:        4,
			ExitFunc:     nil,
		},
		Data:  map[string]interface{}{},
		Time:  time.Now(),
		Level: 1,
		Caller: &runtime.Frame{
			PC:       0,
			Func:     nil,
			Function: "/src/runtime",
			File:     "malloc.go",
			Line:     0,
			Entry:    0,
		},
		Message: "This is a test log",
		Buffer:  nil,
		Context: context.Background(),
	}

	if _, err := format.Format(entry); err != nil {
		t.Fatal(err.Error())
	}
}
