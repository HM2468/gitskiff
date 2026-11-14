package catfile

import (
	"context"
	"io"
)

// MaxDrainSize bounds extra work done to retain a partially consumed reader.
const MaxDrainSize = 16 * 1024 * 1024

// DrainSmallObject is called by the owning RPC before releasing its reader,
// never by the cache's concurrent cancellation watcher. Larger objects are
// left dirty and their processes are discarded as before.
func DrainSmallObject(ctx context.Context, object *Object) error {
	if ctx.Err() != nil || object.Size > MaxDrainSize {
		return nil
	}
	_, err := io.Copy(io.Discard, object)
	if err == nil && object.isDirty() {
		return io.ErrUnexpectedEOF
	}
	return err
}
