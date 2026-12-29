package catfile

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	pathPkg "path"
	"path/filepath"
	"strings"

	"gitskiff.dev/gitaly/v15/internal/git"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
)

type revisionPath struct{ revision, path string }

// TreeEntryFinder is a struct for searching through a tree with caching.
type TreeEntryFinder struct {
	objectReader     ObjectReader
	objectInfoReader ObjectInfoReader
	treeCache        map[revisionPath]*rawTree
}

// NewTreeEntryFinder initializes a TreeEntryFinder with an empty tree cache.
func NewTreeEntryFinder(objectReader ObjectReader, objectInfoReader ObjectInfoReader) *TreeEntryFinder {
	return &TreeEntryFinder{
		objectReader:     objectReader,
		objectInfoReader: objectInfoReader,
		treeCache:        make(map[revisionPath]*rawTree),
	}
}

// FindByRevisionAndPath returns a TreeEntry struct for the object present at the revision/path pair.
func (tef *TreeEntryFinder) FindByRevisionAndPath(ctx context.Context, revision, path string) (*gitalypb.TreeEntry, error) {
	dir := pathPkg.Dir(path)
	cacheKey := revisionPath{revision: revision, path: dir}
	tree, ok := tef.treeCache[cacheKey]
	if !ok {
		object, rootOid, err := readTreeObject(ctx, tef.objectReader, tef.objectInfoReader, revision, dir)
		if err != nil {
			return nil, err
		}
		if object != nil {
			data := make([]byte, object.Size)
			if _, err := io.ReadFull(object, data); err != nil {
				return nil, fmt.Errorf("read tree: %w", err)
			}
			tree = &rawTree{data: data, rootOid: rootOid, treeOid: object.Oid.String(), oidSize: len(object.Oid) / 2}
		}
		tef.treeCache[cacheKey] = tree
	}
	if tree == nil {
		return nil, nil
	}
	return tree.findEntry(revision, dir, path)
}

type rawTree struct {
	data             []byte
	rootOid, treeOid string
	oidSize          int
	searched         bool
	index            map[string]int
}

func extractEntryInfoFromTreeData(treeData io.Reader, commitOid, rootOid, rootPath, oid string) ([]*gitalypb.TreeEntry, error) {
	if len(oid) == 0 {
		return nil, fmt.Errorf("empty tree oid")
	}

	if len(oid) != 40 && len(oid) != 64 {
		return nil, fmt.Errorf("invalid tree oid length")
	}
	oidSize := int64(len(oid) / 2)
	bufReader := bufio.NewReader(treeData)

	var entries []*gitalypb.TreeEntry
	oidBuf := &bytes.Buffer{}

	for {
		modeBytes, err := bufReader.ReadBytes(' ')
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil || len(modeBytes) <= 1 {
			return nil, fmt.Errorf("read entry mode: %w", err)
		}
		modeBytes = modeBytes[:len(modeBytes)-1]

		filename, err := bufReader.ReadBytes('\x00')
		if err != nil || len(filename) <= 1 {
			return nil, fmt.Errorf("read entry path: %w", err)
		}
		filename = filename[:len(filename)-1]

		oidBuf.Reset()
		if _, err := io.CopyN(oidBuf, bufReader, oidSize); err != nil {
			return nil, fmt.Errorf("read entry oid: %w", err)
		}

		treeEntry, err := git.NewTreeEntry(commitOid, rootOid, rootPath, filename, oidBuf.Bytes(), modeBytes)
		if err != nil {
			return nil, fmt.Errorf("new entry info: %w", err)
		}
		treeEntry.TreeOid = oid

		entries = append(entries, treeEntry)
	}

	return entries, nil
}

// TreeEntries returns the entries of a tree in given revision and path.
func TreeEntries(
	ctx context.Context,
	objectReader ObjectReader,
	objectInfoReader ObjectInfoReader,
	revision, path string,
) (_ []*gitalypb.TreeEntry, returnedErr error) {
	treeObj, rootOid, err := readTreeObject(ctx, objectReader, objectInfoReader, revision, path)
	if err != nil || treeObj == nil {
		return nil, err
	}
	if path == "." {
		path = ""
	}
	return extractEntryInfoFromTreeData(treeObj, revision, rootOid, path, treeObj.Oid.String())
}

// readTreeObject retains the fork-specific root metadata and historical handling
// of missing/non-tree paths. Callers must consume the returned tree completely.
func readTreeObject(ctx context.Context, objectReader ObjectReader, objectInfoReader ObjectInfoReader, revision, path string) (*Object, string, error) {
	if path == "." {
		path = ""
	}

	// If we ask 'git cat-file' for a path outside the repository tree it
	// blows up with a fatal error. So, we avoid asking for this.
	if strings.HasPrefix(filepath.Clean(path), "../") {
		return nil, "", nil
	}

	rootTreeInfo, err := objectInfoReader.Info(ctx, git.Revision(revision+"^{tree}"))
	if err != nil {
		if IsNotFound(err) {
			return nil, "", nil
		}

		return nil, "", err
	}
	rootOid := rootTreeInfo.Oid.String()

	treeObj, err := objectReader.Object(ctx, git.Revision(fmt.Sprintf("%s:%s", revision, path)))
	if err != nil {
		if IsNotFound(err) {
			return nil, "", nil
		}
		return nil, "", err
	}

	// The tree entry may not refer to a subtree, but instead to a blob. Historically, we have
	// simply ignored such objects altogether and didn't return an error, so we keep the same
	// behaviour.
	if treeObj.Type != "tree" {
		if _, err := io.Copy(io.Discard, treeObj); err != nil {
			return nil, "", fmt.Errorf("discarding object: %w", err)
		}

		return nil, "", nil
	}

	return treeObj, rootOid, nil
}

// findEntry returns the entry of the tree whose path is equal to path, where rootPath is
// the path of the tree itself. Only the matching entry is parsed into a TreeEntry.
func (t *rawTree) findEntry(commitOid, rootPath, path string) (*gitalypb.TreeEntry, error) {
	// Tree entry names never contain a slash, so only an entry named after the last path
	// component can match.
	name := pathPkg.Base(path)

	offset, found, err := t.lookup(name)
	if err != nil || !found {
		return nil, err
	}

	mode, filename, oid, _, err := t.parseEntry(offset)
	if err != nil {
		return nil, err
	}

	treeEntry, err := git.NewTreeEntry(commitOid, t.rootOid, rootPath, filename, oid, mode)
	if err != nil {
		return nil, fmt.Errorf("new entry info: %w", err)
	}

	// The entry path is cleaned, so it doesn't match if the requested path isn't clean.
	if string(treeEntry.GetPath()) != path {
		return nil, nil
	}

	treeEntry.TreeOid = t.treeOid
	return treeEntry, nil
}

// lookup returns the offset of the first entry with the given name.
func (t *rawTree) lookup(name string) (int, bool, error) {
	if t.searched && t.index == nil {
		if err := t.buildIndex(); err != nil {
			return 0, false, err
		}
	}
	t.searched = true

	if t.index != nil {
		offset, ok := t.index[name]
		return offset, ok, nil
	}

	for offset := 0; offset < len(t.data); {
		_, filename, _, next, err := t.parseEntry(offset)
		if err != nil {
			return 0, false, err
		}

		if string(filename) == name {
			return offset, true, nil
		}

		offset = next
	}

	return 0, false, nil
}

func (t *rawTree) buildIndex() error {
	index := make(map[string]int)

	for offset := 0; offset < len(t.data); {
		_, filename, _, next, err := t.parseEntry(offset)
		if err != nil {
			return err
		}

		if _, ok := index[string(filename)]; !ok {
			index[string(filename)] = offset
		}

		offset = next
	}

	t.index = index

	return nil
}

// parseEntry parses the entry at the given offset and returns the offset of the next entry.
func (t *rawTree) parseEntry(offset int) (mode, filename, oid []byte, next int, _ error) {
	data := t.data[offset:]

	modeEnd := bytes.IndexByte(data, ' ')
	if modeEnd <= 0 {
		return nil, nil, nil, 0, errors.New("read entry mode: invalid tree entry")
	}

	nameEnd := bytes.IndexByte(data[modeEnd+1:], 0)
	if nameEnd <= 0 {
		return nil, nil, nil, 0, errors.New("read entry path: invalid tree entry")
	}
	nameEnd += modeEnd + 1

	oidEnd := nameEnd + 1 + t.oidSize
	if oidEnd > len(data) {
		return nil, nil, nil, 0, errors.New("read entry oid: invalid tree entry")
	}

	return data[:modeEnd], data[modeEnd+1 : nameEnd], data[nameEnd+1 : oidEnd], offset + oidEnd, nil
}
