package proxy

import (
	"strconv"
	"strings"
)

// HostPort joins a host and port into a "host:port" address,
// bracketing IPv6 hosts, e.g. "2001:db8::1" → "[2001:db8::1]:22".
func HostPort(host string, port int) string {
	if strings.IndexByte(host, ':') != -1 {
		return "[" + host + "]:" + strconv.Itoa(port)
	}
	return host + ":" + strconv.Itoa(port)
}

// GrpcAddress builds the gRPC dial address used by the gitaly client,
// e.g. "tcp://127.0.0.1:9999".
func GrpcAddress(host string, port int) string {
	return "tcp://" + HostPort(host, port)
}
