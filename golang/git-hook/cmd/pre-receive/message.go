package main

import (
	"fmt"
	"os"
)

// print welcome message to Stderr
func printWelcome() {
	fmt.Fprintf(os.Stderr, "Powered by \x1b[01;33m%s \x1b[0m[%s]\n", config.App.Logo, VERSION)
}

// print push trace id to Stderr
func printTraceFlag(session string) {
	fmt.Fprintf(os.Stderr, "Push trace ID: %s\n", session)
}

func printAuthError(err error) {
	fmt.Fprintf(os.Stderr, "Authorization failed: %s\n", err)
}

// print single file overflow message to Stderr
func printSingleFileOverflow() {
	fmt.Fprintln(os.Stderr, "Please remove these files from the commit history and push again")
	fmt.Fprintln(os.Stderr, "Tip: consider tracking large files with Git LFS instead:")
	fmt.Fprintln(os.Stderr, "  git lfs install")
	fmt.Fprintln(os.Stderr, "  git lfs track \"*.bin\"    # replace with your file pattern")
	fmt.Fprintln(os.Stderr, "  git add .gitattributes")
}

func printFileWarning(num int, quota int64) {
	fmt.Fprintf(os.Stderr, "Warning: %d files in this repository are larger than %dMB\nSome of them are listed below:\n", num, quota)
}

func printFileWarningList(oid string, sizeMB float64) {
	fmt.Fprintf(os.Stderr, "File %s: %.3fMB\n", oid, sizeMB)
}

func printBeforeSeeFileName() {
	fmt.Fprintln(os.Stderr, "Run the command below to locate the file name:")
}

func printFileIndexExceeds(oid string, size float64, quota int64) {
	fmt.Fprintf(os.Stderr, "Large object detected: %s is %.3fMB, exceeding the quota of %dMB\n", oid, size, quota)
}

func printIllegalOffset(off, pre uint64) {
	fmt.Fprintf(os.Stderr, "Object offset %d is beyond the remaining pack size %d\n", off, pre)
}

func printFileIndexExceedsPushConfig(oid string, size float64, quota int64) {
	fmt.Fprintf(os.Stderr, "Large object detected: %s is %.3fMB, exceeding the push-rule limit of %dMB\n", oid, size, quota)
}

func printFileExceeds(oid string, size float64, quota int64) {
	fmt.Fprintf(os.Stderr, "File [%s] is %.3fMB, exceeding the quota of %dMB\n", oid, size, quota)
}

func printFileExceedsPushConfig(oid string, size float64, quota int64) {
	fmt.Fprintf(os.Stderr, "File [%s] is %.3fMB, exceeding the push-rule limit of %dMB\n", oid, size, quota)
}

func printSeeFileName(oid string) {
	fmt.Fprintf(os.Stderr, "git rev-list --objects --all | grep %s\n", oid)
}
