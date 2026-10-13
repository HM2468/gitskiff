# Pitfalls of Timeout Handling

Using Go's goroutine and channel mechanisms, it's easy to add a timeout mechanism to any piece of code

## Example
For example, to add a timeout mechanism to the `handle` function, you ultimately just call the `handleWithTimeout` function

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

## Explanation
Note the first line of `handleWithTimeout` — this line creates a buffered channel to receive the return value of the `handle` function (`ch := make(chan error, 1)`)

This buffer is crucial. Without it, once `handleWithTimeout` times out, the goroutine created by the `go` statement will be left blocked, and neither GC nor any other mechanism can clean it up, causing memory usage to spike (100,000 timeouts will consume `372860 kB` of memory)
