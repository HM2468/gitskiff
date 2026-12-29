package promtest

import (
	"sync"
)

// MockCounter is a counter for tests that remembers its value.
type MockCounter struct {
	m     sync.RWMutex
	value float64
}

// Value returns the current value.
func (m *MockCounter) Value() float64 {
	m.m.RLock()
	defer m.m.RUnlock()
	return m.value
}

// Inc adds one.
func (m *MockCounter) Inc() {
	m.Add(1)
}

// Add adds v.
func (m *MockCounter) Add(v float64) {
	m.m.Lock()
	defer m.m.Unlock()
	m.value += v
}
