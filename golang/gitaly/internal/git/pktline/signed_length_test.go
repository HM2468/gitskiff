package pktline

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestScannerRejectsSignedLength(t *testing.T) {
	for _, input := range []string{"+004", "-000", "-001", "+00fhello world"} {
		scanner := NewScanner(strings.NewReader(input))
		require.False(t, scanner.Scan(), input)
		require.Error(t, scanner.Err(), input)
	}
}
