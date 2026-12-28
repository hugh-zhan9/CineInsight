package main

import (
	"embed"
	"io/fs"
)

//go:embed all:webdist
var rawWebDistFS embed.FS

func embeddedWebDistFS() fs.FS {
	sub, err := fs.Sub(rawWebDistFS, "webdist")
	if err != nil {
		return rawWebDistFS
	}
	return sub
}
