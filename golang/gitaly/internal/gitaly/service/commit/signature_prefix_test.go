package commit

import (
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestExtractSignatureRequiresExactFieldName(t *testing.T) {
	commit := "tree 1111111111111111111111111111111111111111\ngpgsig-garbage ordinary header\n\nmessage\n"
	signature, text, err := ExtractSignature(strings.NewReader(commit))
	require.NoError(t, err)
	require.Empty(t, signature)
	require.Equal(t, commit, string(text))
}
