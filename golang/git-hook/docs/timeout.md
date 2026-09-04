# 超时处理的陷阱

借助golang的goroutine和channel机制，可以很方便的为任意代码实现超时机制

## 示例
比如为`handle`函数追加超时机制，最终通过调用`handleWithTimeout`函数即可

```go
func handle() error {
}

func handleWithTimeout(tumeout time.Duration) error {
  ch := make(chan error, 1)
  go func() {
    ch <- handle()
  }()

  select {
    case err := <- ch:
      return err
    case time.After(timeout):
      return errors.New("handle timeout!")
  }
}
```

## 说明
注意`handleWithTimeout`的第一行，这一行创建了一个带有缓冲区的channel来接收`handle`函数的返回值（`ch := make(chan error, 1)`）

这个缓冲区非常重要，如果没有缓冲区，`handleWithTimeout`超时结束之后，通过`go`命令创建的goroutine将会卡住，gc或其他机制都无法清理这些goroutine，导致内存暴涨（10万次超时，会占用`372860 kB`内存）
