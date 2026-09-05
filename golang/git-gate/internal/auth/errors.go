package auth

import "errors"

var (
	ErrEncodeAuthReq                = errors.New("Internal Server Error <Encode Auth Data>")
	ErrDecodeAuthRes                = errors.New("Authorization server is unavailable <Decode Auth Response>")
	ErrBuildAuthReq                 = errors.New("Internal Server Error <Build Auth Request>")
	ErrRequestAuth                  = errors.New("Authorization server is unavailable")
	ErrRequestTimeout               = errors.New("Authorization server timeout")
	ErrIncorrectAuthorizationResult = errors.New("Incorrect authorization result")
	ErrPublicKeyNotFound            = errors.New("Public key not found")
	ErrInvalidLFSOperation          = errors.New("Invalid LFS Operation")
)
