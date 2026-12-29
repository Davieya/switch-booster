package main

import (
	"archive/zip"
	"bytes"
	"fmt"
	"io"
	"os"
)

// 从内嵌 zip 里取出指定文件并写到 dst
func extractZipSingle(zipData []byte, name, dst string) error {
	zr, err := zip.NewReader(bytes.NewReader(zipData), int64(len(zipData)))
	if err != nil {
		return err
	}
	for _, f := range zr.File {
		if f.Name != name {
			continue
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		defer rc.Close()
		out, err := os.Create(dst)
		if err != nil {
			return err
		}
		defer out.Close()
		if _, err := io.Copy(out, rc); err != nil {
			return err
		}
		return out.Sync()
	}
	return fmt.Errorf("zip 里没有 %s", name)
}
