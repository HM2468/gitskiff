package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"sort"
	"strings"

	"pushguard/internal/debug"
)

type Pack struct {
	IdxSize  uint64
	HashSize uint64
	PackSize uint64
	IdxPath  string

	ObjNameBody []byte
	Indexes     Indexes
}

type Index struct {
	Offset uint64
	Name   string
	Index  int
}

type Indexes []*Index

func (o Indexes) Len() int {
	return len(o)
}

// we need order by offset DESC, So less than is actually greater than
func (o Indexes) Less(i, j int) bool {
	return o[i].Offset > o[j].Offset
}

func (o Indexes) Swap(i, j int) {
	o[i], o[j] = o[j], o[i]
}

func NewPack(packPath string, hashSize uint64) (*Pack, error) {
	const (
		PACK_SUFFIX = ".pack"
		IDX_SUFFIX  = ".idx"
	)

	if !strings.HasSuffix(packPath, PACK_SUFFIX) {
		return nil, fmt.Errorf("invalid pack file path: %s", packPath)
	}

	packInfo, err := os.Stat(packPath)
	if err != nil {
		return nil, err
	}

	idxPath := strings.TrimSuffix(packPath, PACK_SUFFIX) + IDX_SUFFIX

	idxInfo, err := os.Stat(idxPath)
	if err != nil {
		return nil, err
	}

	idx, err := os.Open(idxPath)
	if err != nil {
		return nil, fmt.Errorf("failed to open the pack index file: %s", err)
	}
	defer idx.Close()

	// placeholder
	header := make([]byte, 4)
	_, err = idx.Read(header)
	if err != nil {
		return nil, err
	}

	debug.Fprintf(os.Stderr, "[NewPack] pack path: %s, size: %d, size_uint: %d\n", packPath, packInfo.Size(), uint64(packInfo.Size()))
	debug.Fprintf(os.Stderr, "[NewPack] idx path: %s, size: %d, size_uint: %d\n", idxPath, idxInfo.Size(), uint64(idxInfo.Size()))

	p := &Pack{
		PackSize: uint64(packInfo.Size()),
		IdxSize:  uint64(idxInfo.Size()),
		IdxPath:  idxPath,
		HashSize: hashSize,
	}

	if bytes.Equal(header, []byte{255, 116, 79, 99}) {
		err = p.parseIdxVersion2(idx)
	} else {
		err = p.parseIdxVersion1(idx)
	}

	return p, err
}

func (p *Pack) FilterIndex(rc *RepoCollector) error {
	pre := uint64(p.PackSize - p.HashSize)

	debug.Fprintf(os.Stderr, "[FilterIndex] pack_size: %d, hash_size: %d\n", p.PackSize, p.HashSize)
	debug.Fprintf(os.Stderr, "[FilterIndex] first pre: %d\n", pre)

	for _, v := range p.Indexes {
		if pre < v.Offset {
			printIllegalOffset(v.Offset, pre)
			return ERR_ILLEGAL_ORDER
		}

		size := pre - v.Offset
		pre = v.Offset

		if rc.UserSetFileSizeLimit > 0 && size > uint64(rc.UserSetFileSizeLimit) {
			printFileIndexExceedsPushConfig(p.FindShaByIndex(v), float64(size)/float64(MB), rc.UserSetFileSizeLimit/MB)
			printSingleFileOverflow()
			return ERR_SINGLE_FILE_OVERFLOW
		}

		if size > uint64(rc.SingleFileLimit) {
			printFileIndexExceeds(p.FindShaByIndex(v), float64(size)/float64(MB), rc.SingleFileLimit/MB)
			printSingleFileOverflow()
			return ERR_SINGLE_FILE_OVERFLOW
		}

		if size > uint64(rc.SingleFileWarningLimit) {
			rc.WarningFiles[p.FindShaByIndex(v)] = int64(size)
		}
	}

	return nil
}

func (p *Pack) FindShaByIndex(index *Index) string {
	if len(index.Name) > 0 {
		return index.Name
	}

	i := index.Index
	s := p.ObjNameBody[i*20 : (i+1)*20]
	return fmt.Sprintf("%x", s)
}

func (p *Pack) parseIdxVersion1(idx io.ReadSeeker) error {
	var err error

	_, err = idx.Seek(1016, 1)
	if err != nil {
		return err
	}

	numObjsBytes := make([]byte, 4)
	_, err = idx.Read(numObjsBytes)
	if err != nil {
		return err
	}
	numObjs := uint64(binary.BigEndian.Uint32(numObjsBytes))

	expectIdxSize := 1024 + (p.HashSize+4)*numObjs + p.HashSize*2
	if p.IdxSize != expectIdxSize {
		return errors.New("invalid pack index size (version 1)")
	}

	objNameAndOffs := make([]byte, numObjs*(p.HashSize+4))
	_, err = idx.Read(objNameAndOffs)
	if err != nil {
		return err
	}

	p.Indexes = make([]*Index, numObjs)
	for i := 0; i < int(numObjs); i++ {
		obj := objNameAndOffs[i*24 : (i+1)*24]
		offset := binary.BigEndian.Uint32(obj[:4])
		p.Indexes[i] = &Index{Offset: uint64(offset), Name: fmt.Sprintf("%x", obj[4:])}
	}

	sort.Sort(p.Indexes)

	return nil
}

func (p *Pack) parseIdxVersion2(idx io.ReadSeeker) error {
	var err error
	// version, only parse version 2
	version := make([]byte, 4)
	_, err = idx.Read(version)
	if err != nil {
		return err
	}

	if !bytes.Equal(version, []byte{0, 0, 0, 2}) {
		return errors.New("unsupported pack index version")
	}

	// we only need object count, so skip unuse bytes
	_, err = idx.Seek(1020, 1)
	if err != nil {
		return err
	}

	numObjsBytes := make([]byte, 4)
	_, err = idx.Read(numObjsBytes)
	if err != nil {
		return err
	}
	numObjs := uint64(binary.BigEndian.Uint32(numObjsBytes))

	largeObjectCount := (p.IdxSize - (8 + 1024 + numObjs*p.HashSize + numObjs*4 + numObjs*4 + p.HashSize*2)) / 8

	// read all of object id
	objNames := make([]byte, numObjs*20)
	_, err = idx.Read(objNames)
	if err != nil {
		return err
	}

	p.ObjNameBody = objNames

	// Then come 4-byte CRC32 values
	// TODO skip it
	_, err = idx.Seek(int64(numObjs*4), 1)
	if err != nil {
		return err
	}

	// If the MSB is set, there is an index into the next table
	// otherwise, these are 31 bits each
	offsetBody := make([]byte, numObjs*4)
	_, err = idx.Read(offsetBody)
	if err != nil {
		return err
	}

	var largeOffsetBody []byte
	if largeObjectCount > 0 {
		largeOffsetBody = make([]byte, largeObjectCount*8)
		_, err = idx.Read(largeOffsetBody)
		if err != nil {
			return err
		}
	}

	var (
		MSB   uint32 = 0x80000000
		INDEX uint32 = 0x7fffffff
	)
	p.Indexes = make([]*Index, numObjs)
	for i := 0; i < int(numObjs); i++ {
		offset := binary.BigEndian.Uint32(offsetBody[i*4 : (i+1)*4])
		// check MSB
		if offset&MSB == 0 {
			p.Indexes[i] = &Index{Offset: uint64(offset), Index: i}
			continue
		}

		largeindex := offset & INDEX
		if largeindex >= uint32(largeObjectCount) {
			return errors.New("corrupted large-offset index data")
		}
		largeOffset := binary.BigEndian.Uint64(largeOffsetBody[largeindex*8 : (largeindex+1)*8])
		p.Indexes[i] = &Index{Offset: largeOffset, Index: i}
	}

	packAndIdxCheckSum := make([]byte, 40)
	_, err = idx.Read(packAndIdxCheckSum)
	if err != nil {
		return err
	}

	// TODO check that there isn't any data left
	oneByte := make([]byte, 1)
	_, err = idx.Read(oneByte)
	if errors.Is(err, io.EOF) {
		sort.Sort(p.Indexes)
		return nil
	}

	return errors.New("trailing data found after the pack index checksum")
}
