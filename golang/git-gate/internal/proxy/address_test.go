package proxy

import "testing"

func TestHostPort(t *testing.T) {
	cases := []struct {
		host   string
		port   int
		expect string
	}{
		{"localhost", 80, "localhost:80"},
		{"127.0.0.1", 80, "127.0.0.1:80"},
		{"2001:db8::1", 22, "[2001:db8::1]:22"},
		{"localhost", 65536, "localhost:65536"},
	}

	for _, tc := range cases {
		if actual := HostPort(tc.host, tc.port); actual != tc.expect {
			t.Errorf("HostPort(%q, %d) = %q, want %q", tc.host, tc.port, actual, tc.expect)
		}
	}
}

func TestGrpcAddress(t *testing.T) {
	if actual := GrpcAddress("127.0.0.1", 9999); actual != "tcp://127.0.0.1:9999" {
		t.Errorf("GrpcAddress = %q, want tcp://127.0.0.1:9999", actual)
	}
}
