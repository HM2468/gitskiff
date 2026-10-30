// Package auth implements the shared-secret HMAC request signing used
// between the gitskiff golang services (gitgate, pushguard, lfsd) and
// the Rails app's /api/v1/internal/* endpoints. The protocol must match
// Api::V1::Internal::BaseController#require_internal_signature! exactly:
//
//	signing_string = "{METHOD}\n{PATH}\n{TIMESTAMP}\n{NONCE}\n{BODY_SHA256_HEX}"
//	signature      = hex(HMAC-SHA256(secret, signing_string))
//
// PATH is the request target as sent on the wire: the escaped path plus
// "?query" when there is one (url.URL.RequestURI(), Rails'
// request.fullpath), so query parameters are signed too; the host is not.
// TIMESTAMP is a Unix second count. NONCE is a fresh random value per
// request — never reuse one.
package auth

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"strconv"
	"time"
)

const (
	HeaderTimestamp = "X-Internal-Timestamp"
	HeaderNonce     = "X-Internal-Nonce"
	HeaderSignature = "X-Internal-Signature"
)

// SignRequest computes and sets the three X-Internal-* headers on req.
// body must be the exact bytes that will be transmitted as the request
// body (nil/empty for GET requests or POSTs with no body). Call this
// immediately before the request is sent — the timestamp is generated
// at call time and must fall within the server's clock-skew tolerance.
// req.URL must not change after signing: its path and query are signed.
func SignRequest(req *http.Request, secret string, body []byte) {
	timestamp := strconv.FormatInt(time.Now().Unix(), 10)
	nonce := randomNonceHex(16)
	signature := computeSignature(secret, req.Method, req.URL.RequestURI(), timestamp, nonce, body)

	req.Header.Set(HeaderTimestamp, timestamp)
	req.Header.Set(HeaderNonce, nonce)
	req.Header.Set(HeaderSignature, signature)
}

func computeSignature(secret, method, path, timestamp, nonce string, body []byte) string {
	bodyDigest := sha256.Sum256(body)
	signingString := method + "\n" + path + "\n" + timestamp + "\n" + nonce + "\n" + hex.EncodeToString(bodyDigest[:])

	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(signingString))
	return hex.EncodeToString(mac.Sum(nil))
}

func randomNonceHex(n int) string {
	b := make([]byte, n)
	// crypto/rand.Read only fails if the OS entropy source is
	// unavailable, which is unrecoverable for a process that needs
	// randomness for security purposes — panicking here surfaces that
	// immediately rather than silently signing with a zero nonce.
	if _, err := rand.Read(b); err != nil {
		panic("internalauth: failed to read random bytes: " + err.Error())
	}
	return hex.EncodeToString(b)
}
