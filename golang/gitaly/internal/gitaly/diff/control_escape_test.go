package diff

import (
	"testing"

	"github.com/stretchr/testify/require"
)

func TestUnescapeControlCharacters(t *testing.T) {
	require.Equal(t, []byte("bell\aand\vvertical"), unescape([]byte(`bell\aand\vvertical`)))
}
