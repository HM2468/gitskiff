// Package logging provides structured access/error logging for the
// gitgate proxy servers. Messages are formatted from a LogMsg into fixed
// column layouts and written to rotating log files (lumberjack) or
// stdout.
package logging

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"github.com/sirupsen/logrus"
	"gopkg.in/natefinch/lumberjack.v2"
)

const (
	ISO8601           = "2006-01-02T15:04:05.999Z"
	DefaultTimeFormat = time.RFC3339
	// (#{REQUEST_TIME}) #{CLIENT_HOST} #{CLIENT_IP} #{GL_ID} #{ACCESS_TYPE}/#{RESPONSE_CODE} #{OPERATE} #{PATH_WITH_NAMESPACE} #{URL_PATH} #{PROCESSING_TIME} #{SESSION} #{REQ_BYTES} #{RES_BYTES} #{STORAGE_NAME} #{PROJECT_ID} #{PROJECT_TYPE} #{USER_AGENT}
	ACCESS_FORMAT = "(%s) %s %s %s %s/%d %s %s %s %d %s %d %d %s %d %s %s"
	// (#{REQUEST_TIME}) #{CLIENT_IP} #{ACCESS_TYPE}/#{RESPONSE_CODE} #{OPERATE} (#{ERROR_MSG}) #{PWN} #{SESSION} #{STORAGE_NAME}
	ERROR_FORMAT = "(%s) %s %s/%d %s (%s) %s %s %s"
)

var newlineRegex = regexp.MustCompile("\n")

// LogMsg carries the per-request fields rendered into access and error
// log lines.
type LogMsg struct {
	ClientIP       string // client ip
	GL_ID          string // key-#{key.id} or user-#{user.id}
	UserAgent      string
	ProjectID      int
	ProjectType    string // public / private
	AccessType     string // HTTP or SSH
	ResponseCode   int    // when success: HTTP/200 or SSH/0
	Operate        string // Operate, like 'receive-pack'
	Pwn            string // path with namespace
	UrlPath        string // request.URL.Path for HTTP
	ErrorMsg       string
	ProcessingTime int64
	BeginTime      time.Time
	ResBytes       int64
	ReqBytes       int64
	Session        string
	StorageName    string
	ClientHost     string // Host used by client
}

// Slot owns the access and error loggers.
type Slot struct {
	AccessPath string
	ErrorPath  string
	Format     string
	MaxSize    int
	MaxAge     int
	StdLog     bool
	accessLog  *logrus.Logger
	errorLog   *logrus.Logger
}

// filterMsg replaces empty strings and zero times with "-"
func filterMsg(msg interface{}) interface{} {
	if v, ok := msg.(string); ok && len(v) == 0 {
		return "-"
	}

	if v, ok := msg.(time.Time); ok {
		if v.IsZero() {
			return "-"
		}
		return v.Format(ISO8601)
	}

	return msg
}

// filterMsgs replaces empty strings and zero times with "-"
func filterMsgs(msgs []interface{}) []interface{} {
	var tmp []interface{}
	for _, arg := range msgs {
		tmp = append(tmp, filterMsg(arg))
	}
	return tmp
}

// Init opens the access and error loggers.
func (s *Slot) Init() error {
	var err error
	s.accessLog, err = s.newLog(s.AccessPath)
	if err != nil {
		return err
	}

	s.errorLog, err = s.newLog(s.ErrorPath)

	return err
}

// LogWithFormat logs a message to both the access and the error log.
func (s *Slot) LogWithFormat(msg LogMsg) {
	s.AccessWithFormat(msg)
	s.ErrorWithFormat(msg)
}

// AccessWithFormat logs a message with ACCESS_FORMAT.
func (s *Slot) AccessWithFormat(msg LogMsg) {
	s.Access(ACCESS_FORMAT,
		msg.BeginTime,
		msg.ClientHost,
		msg.ClientIP,
		msg.GL_ID,
		msg.AccessType,
		msg.ResponseCode,
		msg.Operate,
		msg.Pwn,
		msg.UrlPath,
		msg.ProcessingTime,
		msg.Session,
		msg.ReqBytes,
		msg.ResBytes,
		msg.StorageName,
		msg.ProjectID,
		msg.ProjectType,
		msg.UserAgent,
	)
}

// ErrorWithFormat logs a message with ERROR_FORMAT.
func (s *Slot) ErrorWithFormat(msg LogMsg) {
	s.errorLog.Error(fmt.Sprintf(ERROR_FORMAT, filterMsgs([]interface{}{
		msg.BeginTime, msg.ClientIP, msg.AccessType, msg.ResponseCode,
		msg.Operate, msg.ErrorMsg, msg.Pwn, msg.Session, msg.StorageName,
	})...))
}

// Access writes a formatted message to the access log.
func (s *Slot) Access(format string, args ...interface{}) {
	s.accessLog.Info(fmt.Sprintf(format, filterMsgs(args)...))
}

// prepareLogPath makes sure the log directory and file exist before
// lumberjack takes over.
func (s *Slot) prepareLogPath(logPath string) error {
	_, err := os.Stat(logPath)
	if err == nil {
		return nil
	}

	if !errors.Is(err, os.ErrNotExist) {
		return err
	}

	logdir := filepath.Dir(logPath)
	if err := os.MkdirAll(logdir, 0755); err != nil {
		return err
	}

	f, err := os.OpenFile(logPath, os.O_RDWR|os.O_CREATE|os.O_TRUNC, 0644)
	if err != nil {
		return err
	}
	defer f.Close()

	return nil
}

func (s *Slot) newLog(logPath string) (*logrus.Logger, error) {
	logger := logrus.New()

	var file io.Writer
	file = os.Stdout

	if !s.StdLog {
		if err := s.prepareLogPath(logPath); err != nil {
			return nil, err
		}

		file = &lumberjack.Logger{
			Filename: logPath,
			MaxSize:  s.MaxSize,
			MaxAge:   s.MaxAge,
		}
	}

	if s.Format == "json" {
		logger.Formatter = &logrus.JSONFormatter{TimestampFormat: ISO8601}
	} else {
		logger.Formatter = &fastFormatter{TimestampFormat: ISO8601}
	}

	logger.Out = file

	return logger, nil
}

// fastFormatter is a minimal logrus formatter: timestamp, level and
// the message with newlines collapsed to spaces.
type fastFormatter struct {
	TimestampFormat string
}

func (f *fastFormatter) Format(entry *logrus.Entry) ([]byte, error) {
	timeFormat := f.TimestampFormat
	if len(timeFormat) == 0 {
		timeFormat = DefaultTimeFormat
	}
	message := newlineRegex.ReplaceAllString(entry.Message, " ")
	data := fmt.Sprintf("(%s) %s %s\n", entry.Time.Format(timeFormat), strings.ToUpper(entry.Level.String()), message)
	return []byte(data), nil
}
