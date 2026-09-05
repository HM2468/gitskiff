package gate

import (
	"crypto/rand"
	"encoding/hex"
)

// newSessionID returns an 8-character hex string built from 4 random
// bytes (with UUID-style version/variant bits set for readability).
func newSessionID() string {
	b := make([]byte, 4)
	_, _ = rand.Read(b)

	b[1] = (b[1] & 0x0f) | 0x40
	b[3] = (b[3] & 0x3f) | 0x80

	var buf [8]byte
	hex.Encode(buf[0:4], b[0:2])
	hex.Encode(buf[4:], b[2:])
	return string(buf[:])
}

// NewSessionID creates a new random request session id, used to
// correlate log lines and error messages within a single request.
func NewSessionID() string {
	return newSessionID()
}
