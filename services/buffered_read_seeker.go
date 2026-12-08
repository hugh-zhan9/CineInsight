package services

import (
	"bufio"
	"io"
)

type bufferedReadSeeker struct {
	source io.ReadSeeker
	reader *bufio.Reader
}

// NewBufferedReadSeeker wraps source with a 256 KiB read buffer and preserves seeking.
func NewBufferedReadSeeker(source io.ReadSeeker) io.ReadSeeker {
	return newBufferedReadSeeker(source)
}

func newBufferedReadSeeker(source io.ReadSeeker) *bufferedReadSeeker {
	return &bufferedReadSeeker{source: source, reader: bufio.NewReaderSize(source, 256<<10)}
}

func (r *bufferedReadSeeker) Read(p []byte) (int, error) {
	return r.reader.Read(p)
}

func (r *bufferedReadSeeker) Seek(offset int64, whence int) (int64, error) {
	if whence == io.SeekCurrent {
		offset -= int64(r.reader.Buffered())
	}
	pos, err := r.source.Seek(offset, whence)
	if err == nil {
		r.reader.Reset(r.source)
	}
	return pos, err
}
