package main

import (
	"bufio"
	"strings"
	"testing"
)

func TestReadTokenFailsClosed(t *testing.T) {
	good := strings.Repeat("a", 32)
	if got, err := readToken(bufio.NewReader(strings.NewReader(`{"token":"` + good + `"}` + "\n"))); err != nil || got != good {
		t.Fatalf("valid config: got %q, %v", got, err)
	}
	for _, in := range []string{"", "{}\n", "nope\n", `{"token":"short"}` + "\n"} {
		if _, err := readToken(bufio.NewReader(strings.NewReader(in))); err == nil {
			t.Errorf("config %q must be refused", in)
		}
	}
}
