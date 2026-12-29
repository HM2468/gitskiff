package gitlab

import "context"

type receiveMetadataKey struct{}

// ReceiveMetadata carries push identity and transport without changing the
// upstream GitLab client interface. It is signed as part of the HTTP body.
type ReceiveMetadata struct {
	PushID, Protocol, RemoteIP, StorageName string
}

// WithReceiveMetadata returns a context carrying the metadata of a receive.
func WithReceiveMetadata(ctx context.Context, metadata ReceiveMetadata) context.Context {
	return context.WithValue(ctx, receiveMetadataKey{}, metadata)
}

func receiveMetadata(ctx context.Context) ReceiveMetadata {
	metadata, _ := ctx.Value(receiveMetadataKey{}).(ReceiveMetadata)
	return metadata
}
