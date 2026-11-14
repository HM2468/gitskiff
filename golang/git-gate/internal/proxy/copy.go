// Package proxy holds code shared by the http-gate and ssh-gate
// proxy servers: buffered stream copying, git config options shared with
// gitaly, address helpers and common config structs.
package proxy

import (
	"io"
	"sync"
)

var copyBufPool = sync.Pool{
	New: func() any {
		b := make([]byte, 32*1024)
		return &b
	},
}

// CopyTo copies src to dst using a pooled 32KB buffer.
func CopyTo(dst io.Writer, src io.Reader) (written int64, err error) {
	bufp := copyBufPool.Get().(*[]byte)
	defer copyBufPool.Put(bufp)
	return io.CopyBuffer(dst, src, *bufp)
}

// CountingReader counts the bytes read from the wrapped reader. The
// sidechannel proxy helpers do not report transfer sizes, so the gates
// wrap the client-facing streams with these counters for their access
// logs.
type CountingReader struct {
	R io.Reader
	N int64
}

func (cr *CountingReader) Read(p []byte) (int, error) {
	n, err := cr.R.Read(p)
	cr.N += int64(n)
	return n, err
}

// CountingWriter counts the bytes written to the wrapped writer.
type CountingWriter struct {
	W io.Writer
	N int64
}

func (cw *CountingWriter) Write(p []byte) (int, error) {
	n, err := cw.W.Write(p)
	cw.N += int64(n)
	return n, err
}
