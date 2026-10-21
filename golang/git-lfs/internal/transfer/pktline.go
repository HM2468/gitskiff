package transfer

import (
	"bufio"
	"fmt"
	"io"
	"strconv"
	"strings"

	"github.com/cockroachdb/errors"
)

// maxPacketData is the largest payload a single pkt-line may carry: the
// 65520-byte packet limit minus the 4-byte length prefix.
const maxPacketData = 65516

type packetKind int

const (
	packetData packetKind = iota
	packetFlush
	packetDelim
)

var errUnexpectedPacket = errors.New("unexpected packet")

// pktline reads and writes the git pkt-line framing the git-lfs-transfer
// protocol is built on: a 4-hex-digit length prefix (including itself),
// "0000" for flush and "0001" for delim.
type pktline struct {
	r *bufio.Reader
	w *bufio.Writer
}

func newPktline(r io.Reader, w io.Writer) *pktline {
	return &pktline{r: bufio.NewReaderSize(r, maxPacketData+4), w: bufio.NewWriterSize(w, maxPacketData+4)}
}

// readPacket returns the next packet. The returned slice is only valid until
// the next read.
func (p *pktline) readPacket(buf []byte) ([]byte, packetKind, error) {
	var head [4]byte
	if _, err := io.ReadFull(p.r, head[:]); err != nil {
		return nil, 0, err
	}
	n, err := strconv.ParseUint(string(head[:]), 16, 16)
	if err != nil {
		return nil, 0, errors.Newf("invalid packet length %q", head[:])
	}
	switch {
	case n == 0:
		return nil, packetFlush, nil
	case n == 1:
		return nil, packetDelim, nil
	case n < 4 || n > maxPacketData+4:
		return nil, 0, errors.Newf("invalid packet length %d", n)
	}
	data := buf[:n-4]
	if _, err := io.ReadFull(p.r, data); err != nil {
		return nil, 0, errors.Wrap(err, "read packet payload")
	}
	return data, packetData, nil
}

// readText reads one packet and strips the trailing newline of text packets.
func (p *pktline) readText() (string, packetKind, error) {
	var buf [maxPacketData]byte
	data, kind, err := p.readPacket(buf[:])
	if err != nil {
		return "", 0, err
	}
	return strings.TrimSuffix(string(data), "\n"), kind, nil
}

// readList reads text packets up to the given terminator. Any other control
// packet is a protocol error.
func (p *pktline) readList(until packetKind) ([]string, error) {
	var lines []string
	for {
		s, kind, err := p.readText()
		if err != nil {
			return nil, err
		}
		switch kind {
		case packetData:
			lines = append(lines, s)
		case until:
			return lines, nil
		default:
			return nil, errUnexpectedPacket
		}
	}
}

// readArgs reads the argument section of a request, which ends with either a
// delim (data follows) or a flush (request complete).
func (p *pktline) readArgs() (args []string, end packetKind, err error) {
	for {
		s, kind, err := p.readText()
		if err != nil {
			return nil, 0, err
		}
		if kind != packetData {
			return args, kind, nil
		}
		args = append(args, s)
	}
}

func (p *pktline) writeText(s string) error {
	if len(s)+1 > maxPacketData {
		return errors.Newf("text packet too long (%d bytes)", len(s))
	}
	if _, err := fmt.Fprintf(p.w, "%04x%s\n", len(s)+5, s); err != nil {
		return err
	}
	return nil
}

func (p *pktline) writeFlush() error {
	_, err := p.w.WriteString("0000")
	return err
}

func (p *pktline) writeDelim() error {
	_, err := p.w.WriteString("0001")
	return err
}

// Write sends b as binary data packets, never writing an empty packet.
func (p *pktline) Write(b []byte) (int, error) {
	written := 0
	for len(b) > 0 {
		chunk := b[:min(len(b), maxPacketData)]
		if _, err := fmt.Fprintf(p.w, "%04x", len(chunk)+4); err != nil {
			return written, err
		}
		if _, err := p.w.Write(chunk); err != nil {
			return written, err
		}
		written += len(chunk)
		b = b[len(chunk):]
	}
	return written, nil
}

func (p *pktline) flush() error {
	return p.w.Flush()
}

// dataReader exposes the binary data packets of a request as a stream, ending
// at the flush packet that terminates the request.
type dataReader struct {
	pl   *pktline
	buf  [maxPacketData]byte
	rest []byte
	done bool
}

func (d *dataReader) Read(b []byte) (int, error) {
	for len(d.rest) == 0 {
		if d.done {
			return 0, io.EOF
		}
		data, kind, err := d.pl.readPacket(d.buf[:])
		if err != nil {
			return 0, err
		}
		switch kind {
		case packetFlush:
			d.done = true
		case packetData:
			d.rest = data
		default:
			return 0, errUnexpectedPacket
		}
	}
	n := copy(b, d.rest)
	d.rest = d.rest[n:]
	return n, nil
}

// drain discards the rest of the request so the stream stays in sync after
// the store gave up on it early.
func (d *dataReader) drain() error {
	_, err := io.Copy(io.Discard, d)
	return err
}
