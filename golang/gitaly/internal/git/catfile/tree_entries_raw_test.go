package catfile

import (
	"bytes"
	"fmt"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
	"gitskiff.dev/gitaly/v15/internal/git/gittest"
	"gitskiff.dev/gitaly/v15/internal/testhelper"
	"gitskiff.dev/gitaly/v15/internal/testhelper/testcfg"
)

func TestRawTreeMatchesFullParser(t *testing.T) {
	for _, size := range []int{20, 32} {
		t.Run(fmt.Sprint(size), func(t *testing.T) {
			var data bytes.Buffer
			for _, name := range []string{"first", "line\n\xffname", "last"} {
				fmt.Fprintf(&data, "100644 %s%c", name, 0)
				data.Write(bytes.Repeat([]byte{1}, size))
			}
			oid := strings.Repeat("a", 2*size)
			tree := &rawTree{data: data.Bytes(), rootOid: oid, treeOid: oid, oidSize: size}
			entries, err := extractEntryInfoFromTreeData(bytes.NewReader(data.Bytes()), "revision", oid, "dir", oid)
			require.NoError(t, err)
			for i, want := range entries {
				got, err := tree.findEntry("revision", "dir", string(want.GetPath()))
				require.NoError(t, err)
				testhelper.ProtoEqual(t, want, got)
				if i == 0 {
					require.Nil(t, tree.index)
				} else {
					require.Len(t, tree.index, 3)
				}
			}
			for _, path := range []string{"dir/missing", "dir/./first", "dir/first/"} {
				entry, err := tree.findEntry("revision", "dir", path)
				require.NoError(t, err)
				require.Nil(t, entry)
			}
		})
	}
}

func TestRawTreeParsesOnlyMatchedEntry(t *testing.T) {
	data := append([]byte("invalid other\x00"), make([]byte, 20)...)
	data = append(data, []byte("100644 target\x00")...)
	data = append(data, make([]byte, 20)...)
	tree := &rawTree{data: data, oidSize: 20}
	got, err := tree.findEntry("rev", "", "target")
	require.NoError(t, err)
	require.NotNil(t, got)
	_, err = tree.findEntry("rev", "", "other")
	require.Error(t, err)
	for _, data := range [][]byte{[]byte("bad"), []byte("100644 \x00"), []byte("100644 name\x00short")} {
		tree := &rawTree{data: data, oidSize: 20}
		_, err := tree.findEntry("rev", "", "missing")
		require.Error(t, err)
	}
}

func TestTreeEntryFinderRawCache(t *testing.T) {
	ctx := testhelper.Context(t)
	cfg := testcfg.Build(t)
	proto, path := gittest.CreateRepository(t, ctx, cfg, gittest.CreateRepositoryConfig{SkipCreationViaService: true})
	gittest.WriteCommit(t, cfg, path, gittest.WithBranch("main"), gittest.WithTreeEntries(
		gittest.TreeEntry{Mode: "100644", Path: "first", Content: "first"},
		gittest.TreeEntry{Mode: "120000", Path: "link", Content: "first"},
		gittest.TreeEntry{Mode: "100755", Path: "line\n\xffname", Content: "last"},
	))
	cache := NewCache(cfg)
	t.Cleanup(cache.Stop)
	executor := newRepoExecutor(t, cfg, proto)
	reader, err := cache.ObjectReader(ctx, executor)
	require.NoError(t, err)
	info, err := cache.ObjectInfoReader(ctx, executor)
	require.NoError(t, err)
	entries, err := TreeEntries(ctx, reader, info, "main", "")
	require.NoError(t, err)
	finder := NewTreeEntryFinder(reader, info)
	for round := 0; round < 2; round++ {
		for _, want := range entries {
			got, err := finder.FindByRevisionAndPath(ctx, "main", string(want.GetPath()))
			require.NoError(t, err)
			testhelper.ProtoEqual(t, want, got)
		}
	}
	require.Len(t, finder.treeCache, 1)
	for _, path := range []string{"missing", "first/no-file", "../outside"} {
		got, err := finder.FindByRevisionAndPath(ctx, "main", path)
		require.NoError(t, err)
		require.Nil(t, got)
	}
}

func BenchmarkTreeEntryLookup(b *testing.B) {
	var data bytes.Buffer
	for i := 0; i < 10000; i++ {
		fmt.Fprintf(&data, "100644 file-%05d%c", i, 0)
		data.Write(make([]byte, 20))
	}
	oid := strings.Repeat("a", 40)
	b.Run("parse-all", func(b *testing.B) {
		b.ReportAllocs()
		for i := 0; i < b.N; i++ {
			entries, err := extractEntryInfoFromTreeData(bytes.NewReader(data.Bytes()), "rev", oid, "", oid)
			if err != nil || len(entries) != 10000 {
				b.Fatal(err)
			}
		}
	})
	b.Run("single-lookup", func(b *testing.B) {
		b.ReportAllocs()
		for i := 0; i < b.N; i++ {
			tree := &rawTree{data: data.Bytes(), oidSize: 20, rootOid: oid, treeOid: oid}
			entry, err := tree.findEntry("rev", "", "file-09999")
			if err != nil || entry == nil {
				b.Fatal(err)
			}
		}
	})
	b.Run("indexed-lookup", func(b *testing.B) {
		tree := &rawTree{data: data.Bytes(), oidSize: 20, rootOid: oid, treeOid: oid}
		_, _ = tree.findEntry("rev", "", "file-00000")
		_, _ = tree.findEntry("rev", "", "file-00001")
		b.ReportAllocs()
		b.ResetTimer()
		for i := 0; i < b.N; i++ {
			entry, err := tree.findEntry("rev", "", "file-09999")
			if err != nil || entry == nil {
				b.Fatal(err)
			}
		}
	})
}
