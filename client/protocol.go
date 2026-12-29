package main

import (
	"fmt"
	"net"
	"strconv"
	"strings"
	"time"
)

const maxWGConfigChunks = 41

// The server's refusals, which both config requests answer the same way.
// FATAL_AUTH is a prefix the rest of the client keys on: reconnecting clears
// none of these, so a worker meeting one stops and the interface is told why
// rather than being left to retry.
func deniedError(resp string) error {
	reason := strings.TrimPrefix(resp, "DENIED:")
	switch reason {
	case "wrong_password":
		return fmt.Errorf("FATAL_AUTH: wrong connection password")
	case "expired":
		return fmt.Errorf("FATAL_AUTH: the password has expired")
	case "device_mismatch":
		return fmt.Errorf("FATAL_AUTH: the password is bound to another device")
	case "device_limit":
		return fmt.Errorf("FATAL_AUTH: the device limit has been reached")
	default:
		return fmt.Errorf("FATAL_AUTH: access denied (%s)", reason)
	}
}

// RequestConfig asks for the WireGuard config over the DTLS connection.
func RequestConfig(conn net.Conn, localPort, deviceID, password string) (string, error) {
	payload := fmt.Sprintf("GETCONF:%s|%s|%s", localPort, deviceID, password)
	if netifdIsMRTT() {
		payload += "|app-routing2"
	}
	if _, err := conn.Write([]byte(payload)); err != nil {
		return "", fmt.Errorf("sending GETCONF: %w", err)
	}

	b := make([]byte, 4096)
	if err := conn.SetReadDeadline(time.Now().Add(45 * time.Second)); err != nil {
		return "", fmt.Errorf("setting the deadline: %w", err)
	}
	defer conn.SetReadDeadline(time.Time{})
	n, err := conn.Read(b)
	if err != nil {
		return "", fmt.Errorf("reading the config response: %w", err)
	}

	resp := string(b[:n])
	if strings.HasPrefix(resp, "WGCONF2|") {
		return readWGConfigChunks(conn, b, resp)
	}
	if resp == "NOCONF" {
		return "", nil
	}

	if strings.HasPrefix(resp, "DENIED:") {
		return "", deniedError(resp)
	}

	return resp, nil
}

func readWGConfigChunks(conn net.Conn, buffer []byte, frame string) (string, error) {
	var parts []string
	count := 0

	for attempts := 0; attempts < 5*maxWGConfigChunks; attempts++ {
		fields := strings.SplitN(frame, "|", 4)
		if len(fields) != 4 || fields[0] != "WGCONF2" || fields[3] == "" || len(fields[3]) > 800 {
			return "", fmt.Errorf("malformed WireGuard config fragment")
		}
		index, indexErr := strconv.Atoi(fields[1])
		frameCount, countErr := strconv.Atoi(fields[2])
		if indexErr != nil || countErr != nil || frameCount < 2 ||
			frameCount > maxWGConfigChunks || index < 0 || index >= frameCount {
			return "", fmt.Errorf("invalid WireGuard config fragment index")
		}
		if parts == nil {
			parts = make([]string, frameCount)
			count = frameCount
		}
		if count != frameCount || (parts[index] != "" && parts[index] != fields[3]) {
			return "", fmt.Errorf("conflicting WireGuard config fragments")
		}
		parts[index] = fields[3]
		complete := true
		for _, part := range parts {
			if part == "" {
				complete = false
				break
			}
		}
		if complete {
			return strings.Join(parts, ""), nil
		}

		if err := conn.SetReadDeadline(time.Now().Add(5 * time.Second)); err != nil {
			return "", fmt.Errorf("setting config fragment deadline: %w", err)
		}
		for {
			n, err := conn.Read(buffer)
			if err != nil {
				return "", fmt.Errorf("reading config fragment: %w", err)
			}
			if isTunnelDataFrame(buffer[:n]) {
				continue
			}
			frame = string(buffer[:n])
			break
		}
	}

	return "", fmt.Errorf("too many WireGuard config fragments")
}

func isTunnelDataFrame(b []byte) bool {
	if len(b) > 0 && b[0] == 0xFF {
		return true
	}
	return len(b) >= 20 && b[0]>>4 == 4 && b[0]&0x0f >= 5 &&
		int(b[2])<<8|int(b[3]) == len(b)
}

// SendAuth sends the authorization command so the server can tie the connection to a device
func SendAuth(conn net.Conn, deviceID, password string) error {
	payload := fmt.Sprintf("AUTH:%s|%s", deviceID, password)
	if _, err := conn.Write([]byte(payload)); err != nil {
		return fmt.Errorf("sending AUTH: %w", err)
	}

	return nil
}

// RequestRawConfig asks the server for the raw-IP mode configuration
// (no WireGuard) - the server answers "RAWCONF:ip|dns|mtu" (see server.go
// handleConnRaw). ip is empty on the first call, if the server has not assigned one yet.
func RequestRawConfig(conn net.Conn, deviceID, password string) (ip, dnsCSV string, mtu int, err error) {
	payload := fmt.Sprintf("GETCONF_RAW:%s|%s", deviceID, password)
	if _, err = conn.Write([]byte(payload)); err != nil {
		return "", "", 0, fmt.Errorf("sending GETCONF_RAW: %w", err)
	}

	b := make([]byte, 4096)
	if err = conn.SetReadDeadline(time.Now().Add(45 * time.Second)); err != nil {
		return "", "", 0, fmt.Errorf("setting the deadline: %w", err)
	}
	n, readErr := conn.Read(b)
	_ = conn.SetReadDeadline(time.Time{})
	if readErr != nil {
		return "", "", 0, fmt.Errorf("reading the RAWCONF response: %w", readErr)
	}

	resp := string(b[:n])
	if resp == "NOCONF" {
		return "", "", 0, nil
	}
	if strings.HasPrefix(resp, "DENIED:") {
		return "", "", 0, deniedError(resp)
	}
	if !strings.HasPrefix(resp, "RAWCONF:") {
		return "", "", 0, fmt.Errorf("unexpected RAWCONF response: %q", resp)
	}

	parts := strings.Split(strings.TrimPrefix(resp, "RAWCONF:"), "|")
	if len(parts) != 3 {
		return "", "", 0, fmt.Errorf("malformed RAWCONF: %q", resp)
	}
	mtuVal, convErr := strconv.Atoi(strings.TrimSpace(parts[2]))
	if convErr != nil {
		return "", "", 0, fmt.Errorf("malformed MTU in RAWCONF: %q", parts[2])
	}
	return strings.TrimSpace(parts[0]), strings.TrimSpace(parts[1]), mtuVal, nil
}
