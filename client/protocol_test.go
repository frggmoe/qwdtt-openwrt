package main

import (
	"fmt"
	"net"
	"strings"
	"testing"
)

func TestRequestConfigMRTTReadsChunkedWGConfig(t *testing.T) {
	t.Setenv("MRTT_NETIFD", "1")

	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()

	config := "[Interface]\nPrivateKey = private\n[Peer]\nPublicKey = public\n"
	middle := len(config) / 2
	serverDone := make(chan string, 1)
	go func() {
		request := make([]byte, 256)
		n, err := server.Read(request)
		if err != nil {
			serverDone <- "read request: " + err.Error()
			return
		}
		if _, err := fmt.Fprintf(server, "WGCONF2|1|2|%s", config[middle:]); err != nil {
			serverDone <- "write second fragment: " + err.Error()
			return
		}
		if _, err := fmt.Fprintf(server, "WGCONF2|0|2|%s", config[:middle]); err != nil {
			serverDone <- "write first fragment: " + err.Error()
			return
		}
		serverDone <- string(request[:n])
	}()

	got, err := RequestConfig(client, "9000", "slot-id", "password")
	if err != nil {
		t.Fatal(err)
	}
	if got != config {
		t.Fatalf("config mismatch:\n got %q\nwant %q", got, config)
	}
	if request := <-serverDone; request != "GETCONF:9000|slot-id|password|app-routing2" {
		t.Fatalf("unexpected MRTT config request: %q", request)
	}
}

func TestRequestConfigKeepsQWDTTRequestFormat(t *testing.T) {
	t.Setenv("MRTT_NETIFD", "0")

	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()

	serverDone := make(chan string, 1)
	go func() {
		request := make([]byte, 256)
		n, err := server.Read(request)
		if err != nil {
			serverDone <- "read request: " + err.Error()
			return
		}
		if _, err := server.Write([]byte("NOCONF")); err != nil {
			serverDone <- "write response: " + err.Error()
			return
		}
		serverDone <- string(request[:n])
	}()

	got, err := RequestConfig(client, "9000", "slot-id", "password")
	if err != nil {
		t.Fatal(err)
	}
	if got != "" {
		t.Fatalf("expected no config, got %q", got)
	}
	if request := <-serverDone; request != "GETCONF:9000|slot-id|password" {
		t.Fatalf("unexpected qWDTT config request: %q", request)
	}
}

func TestReadWGConfigChunksRejectsMalformedFrame(t *testing.T) {
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()

	go func() {
		_, _ = server.Write([]byte("WGCONF2|3|2|invalid"))
	}()
	_, err := readWGConfigChunks(client, make([]byte, 4096), "WGCONF2|0|2|first")
	if err == nil || !strings.Contains(err.Error(), "index") {
		t.Fatalf("expected invalid index error, got %v", err)
	}
}
