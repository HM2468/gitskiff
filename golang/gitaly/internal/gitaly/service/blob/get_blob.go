package blob

import (
	"fmt"
	"io"

	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/internal/git/catfile"
	"gitskiff.dev/gitaly/v15/internal/structerr"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
)

func (s *server) GetBlob(in *gitalypb.GetBlobRequest, stream gitalypb.BlobService_GetBlobServer) (returnedErr error) {
	ctx := stream.Context()

	repo := s.localrepo(in.GetRepository())

	if err := validateRequest(in); err != nil {
		return structerr.NewInvalidArgument("GetBlob: %v", err)
	}

	objectReader, err := s.catfileCache.ObjectReader(stream.Context(), repo)
	if err != nil {
		return structerr.NewInternal("GetBlob: %v", err)
	}

	blob, err := objectReader.Object(ctx, git.Revision(in.GetOid()))
	if err != nil {
		if catfile.IsNotFound(err) {
			if err := stream.Send(&gitalypb.GetBlobResponse{}); err != nil {
				return structerr.NewUnavailable("%w", err)
			}
			return nil
		}
		return structerr.NewInternal("GetBlob: %v", err)
	}

	defer func() {
		if err := catfile.DrainSmallObject(ctx, blob); err != nil && returnedErr == nil {
			returnedErr = structerr.NewInternal("draining blob: %w", err)
		}
	}()
	if blob.Type != "blob" {
		if err := stream.Send(&gitalypb.GetBlobResponse{}); err != nil {
			return structerr.NewUnavailable("%w", err)
		}
		return nil
	}

	readLimit := blob.Size
	if in.GetLimit() >= 0 && in.GetLimit() < readLimit {
		readLimit = in.GetLimit()
	}
	firstMessage := &gitalypb.GetBlobResponse{
		Size: blob.Size,
		Oid:  blob.Oid.String(),
	}

	if readLimit == 0 {
		if err := stream.Send(firstMessage); err != nil {
			return structerr.NewUnavailable("%w", err)
		}
		return nil
	}

	sw := streamio.NewWriter(func(p []byte) error {
		msg := &gitalypb.GetBlobResponse{}
		if firstMessage != nil {
			msg = firstMessage
			firstMessage = nil
		}
		msg.Data = p
		return stream.Send(msg)
	})

	_, err = io.CopyN(sw, blob, readLimit)
	if err != nil {
		return structerr.NewUnavailable("GetBlob: send: %v", err)
	}

	return nil
}

func validateRequest(in *gitalypb.GetBlobRequest) error {
	if len(in.GetOid()) == 0 {
		return fmt.Errorf("empty Oid")
	}
	return nil
}
