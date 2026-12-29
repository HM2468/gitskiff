package testhelper

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// CheckGpgSigned requires that signature is a valid GPG signature of signatureField by the given key.
func CheckGpgSigned(t *testing.T, ctx context.Context, secretKeyPath string, signature, signatureField []byte) {
	defer func() {
		if testHome, ok := os.LookupEnv("HOME"); ok {
			if strings.HasSuffix(testHome, "testdata/home") {
				_ = os.RemoveAll(filepath.Join(testHome, ".gnupg"))
			}
		}
	}()

	gpgBinPath, err := exec.LookPath("gpg2")
	if err != nil {
		gpgBinPath, err = exec.LookPath("gpg")
	}
	require.NoError(t, err)

	cmd := exec.CommandContext(ctx, gpgBinPath, "--import-options", "restore", "--import", secretKeyPath)
	require.NoError(t, cmd.Run())

	tmpFile, err := os.CreateTemp("", "sig")
	require.NoError(t, err)
	defer func() { _ = os.Remove(tmpFile.Name()) }()

	_, err = tmpFile.Write(signature)
	require.NoError(t, err)
	require.NoError(t, tmpFile.Close())

	cmd = exec.CommandContext(ctx, gpgBinPath, "--keyid-format", "long", "--verify", tmpFile.Name(), "-")
	cmd.Stdin = bytes.NewReader(signatureField)
	require.NoError(t, cmd.Run())
}
