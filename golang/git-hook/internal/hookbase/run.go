package hookbase

import (
	"time"

	"pushguard/internal/log"
)

// Run wraps a hook's business logic with the unified deferred logging:
// on error the message is written to the error log with ExitError, and it
// is always written to the access log with the elapsed payload time.
func Run(logger *log.Logger, fn func(msg *log.Message) error) ExitCode {
	start := time.Now()
	msg := log.NewMessage()

	var err error
	defer func() {
		if err != nil {
			msg.ExitCode = int(ExitError)
			logger.ErrorWithFormat(msg)
		}
		msg.PayloadTime = time.Since(start).Milliseconds()
		logger.AccessWithFormat(msg)
	}()

	err = fn(msg)

	if err != nil {
		return ExitError
	}
	return ExitSuccess
}
