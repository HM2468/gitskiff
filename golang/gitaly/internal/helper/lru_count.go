package helper

import (
	"container/list"
	"sync"
)

type LruCounter struct {
	m          sync.Mutex
	maxEntries int
	threshold  int
	ll         *list.List
	cache      map[string]*list.Element
}

type entry struct {
	key   string
	value int
}

func NewLruCounter(maxEntries, threshold int) *LruCounter {
	return &LruCounter{
		maxEntries: maxEntries,
		threshold:  threshold,
		ll:         list.New(),
		cache:      make(map[string]*list.Element),
	}
}

func (c *LruCounter) Incr(key string) int {
	c.m.Lock()
	defer c.m.Unlock()

	if ee, ok := c.cache[key]; ok {
		c.ll.MoveToFront(ee)
		ee.Value.(*entry).value += 1
		return ee.Value.(*entry).value
	}

	ele := c.ll.PushFront(&entry{key, 1})
	c.cache[key] = ele

	if c.maxEntries != 0 && c.ll.Len() > c.maxEntries {
		c.removeOldest()
	}

	return ele.Value.(*entry).value
}

func (c *LruCounter) Max() (string, bool) {
	c.m.Lock()
	defer c.m.Unlock()

	maxE := c.ll.Front()
	if maxE == nil {
		return "", false
	}
	for e := maxE.Next(); e != nil; e = e.Next() {
		if e.Value.(*entry).value > maxE.Value.(*entry).value {
			maxE = e
		}
	}

	if maxE.Value.(*entry).value < c.threshold {
		return "", false
	}

	c.removeElement(maxE)

	return maxE.Value.(*entry).key, true
}

func (c *LruCounter) Len() int {
	c.m.Lock()
	defer c.m.Unlock()

	return c.ll.Len()
}

func (c *LruCounter) Clear() {
	c.m.Lock()
	defer c.m.Unlock()

	c.ll = list.New()
	c.cache = make(map[string]*list.Element)
}

func (c *LruCounter) removeOldest() {
	ele := c.ll.Back()
	if ele != nil {
		c.removeElement(ele)
	}
}

func (c *LruCounter) removeElement(e *list.Element) {
	c.ll.Remove(e)
	kv := e.Value.(*entry)
	delete(c.cache, kv.key)
}
