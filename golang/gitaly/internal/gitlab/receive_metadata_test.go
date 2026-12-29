package gitlab

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/sirupsen/logrus"
	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config"
	"gitskiff.dev/gitaly/v15/internal/gitaly/config/prometheus"
)

func TestReceiveMetadataDelivery(t *testing.T) {
	var requests []map[string]interface{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]interface{}
		require.NoError(t, json.NewDecoder(r.Body).Decode(&body))
		requests = append(requests, body)
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"status":true,"reference_counter_decreased":true}`))
	}))
	defer server.Close()
	client, err := NewHTTPClient(logrus.New(), config.Gitlab{URL: server.URL, Secret: "test-secret"}, config.TLS{}, prometheus.Config{}) //nolint:forbidigo // no injected logger here
	require.NoError(t, err)
	ctx := WithReceiveMetadata(context.Background(), ReceiveMetadata{PushID: "one-push", Protocol: "web", RemoteIP: "127.0.0.1", StorageName: "storage"})
	changes := "old new refs/heads/main\nold new refs/tags/v1\n"
	ok, _, err := client.Allowed(ctx, AllowedParams{GLID: "user-1", GLRepository: "repo-1", GLProtocol: "web", Changes: changes})
	require.NoError(t, err)
	require.True(t, ok)
	ok, _, err = client.PostReceive(ctx, "repo-1", "user-1", changes)
	require.NoError(t, err)
	require.True(t, ok)
	require.Len(t, requests, 2)
	for _, request := range requests {
		require.Equal(t, "one-push", request["push_id"])
		require.Equal(t, changes, request["changes"])
	}
	require.Equal(t, "web", requests[1]["protocol"])
	require.Equal(t, "storage", requests[1]["storage_name"])
}
