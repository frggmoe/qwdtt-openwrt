package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"strconv"
	"strings"
	"unicode"
)

// What an imported server link sets on an interface. Read by the LuCI import
// dialog and by setup.sh, which is why it is printed rather than applied here.
type linkSettings struct {
	PeerHost     string   `json:"peer_host"`
	PeerPort     string   `json:"peer_port"` // empty: the mode's own default
	ListenPort   string   `json:"listen_port,omitempty"`
	Password     string   `json:"password"`
	Hashes       []string `json:"hashes"`
	Workers      int      `json:"workers,omitempty"`
	Name         string   `json:"name,omitempty"`
	ServerAccess string   `json:"server_access,omitempty"`
	Warnings     []string `json:"warnings,omitempty"`
}

// The upstream server's admin API port. The Android app's admin screen writes
// it into the links it shares, where it is not a tunnel listener at all.
const linkAdminPort = "56002"

// The no-DTLS listener's port, which the link never names: the app keeps it in
// its own settings and replaces the link's port with it, as it does for RAW.
const linkDirectPort = "56002"

// runParseLink reads a link from stdin, so that it stays out of the process
// list, and prints its settings as JSON for the mode given.
func runParseLink(mode string, noDTLS, mrttOnly bool) int {
	raw, err := io.ReadAll(io.LimitReader(os.Stdin, 64<<10))
	if err == nil {
		err = validateParseLinkScheme(string(raw), mrttOnly)
	}
	if err == nil {
		var s linkSettings
		if s, err = parseLink(string(raw), mode, noDTLS); err == nil {
			err = json.NewEncoder(os.Stdout).Encode(s)
		}
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	return 0
}

func validateParseLinkScheme(raw string, mrttOnly bool) error {
	isMRTT := strings.HasPrefix(strings.ToLower(strings.TrimSpace(raw)), "mrtt://")
	if isMRTT != mrttOnly {
		if mrttOnly {
			return errors.New("the MRTT importer accepts only mrtt:// links")
		}
		return errors.New("import mrtt:// links from Applications -> Services -> MRTT")
	}
	return nil
}

// A link names the server and, at best, its DTLS port: the mode is the
// user's choice, and the RAW and no-DTLS listeners have ports of their own.
func parseLink(raw, mode string, noDTLS bool) (linkSettings, error) {
	l, port, err := readLink(raw)
	if err != nil {
		return l, err
	}
	switch {
	case mode == "rawtun":
	case noDTLS:
		l.PeerPort = linkDirectPort
	case port == linkAdminPort:
		l.Warnings = append(l.Warnings, "admin_port")
	default:
		l.PeerPort = port
	}
	return l, nil
}

// readLink returns the settings and the server port as the link wrote it.
func readLink(raw string) (linkSettings, string, error) {
	raw = strings.TrimSpace(strings.TrimPrefix(raw, string(rune(0xFEFF))))
	lower := strings.ToLower(raw)

	var l linkSettings
	var peer, port, hashes, workerText string
	switch {
	case strings.HasPrefix(lower, "mrtt://"):
		fields, err := readMrttLink(raw)
		if err != nil {
			return l, "", err
		}
		peer = net.JoinHostPort(fields["host"], fields["peer"])
		port = fields["peer"]
		l.Password = fields["password"]
		l.ListenPort = fields["client"]
		l.Name = fields["name"]
		l.ServerAccess = fields["sa"]
		workerText = fields["workers"]

	case strings.HasPrefix(lower, "qwdtt:"):
		_, query, _ := strings.Cut(raw, "?")
		q, err := url.ParseQuery(query)
		if err != nil {
			return l, "", fmt.Errorf("unreadable qwdtt link: %w", err)
		}
		peer = q.Get("peer")
		port = first(q.Get("dtls_port"), q.Get("server_port"))
		l.Password = first(q.Get("pass"), q.Get("password"))
		hashes = first(q.Get("hashes"), q.Get("vk"), q.Get("vkHashes"), q.Get("hash"))
		l.ListenPort = first(q.Get("port"), q.Get("listenPort"))
		l.Name = q.Get("name")
		l.ServerAccess = first(q.Get("sa"), q.Get("server_access"))
		workerText = q.Get("workers")

	case strings.HasPrefix(lower, "wdtt://"):
		body := raw[len("wdtt://"):]
		body, l.Name, _ = strings.Cut(body, "#")
		if m, err := profileJSON(body); err == nil {
			peer, l.Password, hashes, l.ListenPort, l.Name = fromProfile(m, l.Name)
			l.ServerAccess = profileServerAccess(m)
			workerText = field(m, "workers")
			break
		}
		// host:dtls_port:wg_port:local_port:password[:hash]; the server's
		// WireGuard port is internal to it and of no use to the client.
		parts := strings.Split(body, ":")
		if len(parts) < 5 {
			return l, "", errors.New("unreadable wdtt link: expected host:port:port:port:password[:hash]")
		}
		peer = net.JoinHostPort(parts[0], parts[1])
		l.ListenPort, l.Password = parts[3], parts[4]
		hashes = strings.Join(parts[5:], ":")

	case strings.Contains(lower, "/call/join/"):
		return l, "", errors.New("a VK call link carries a hash, not a server: add it to the hash list instead")

	default:
		m, err := profileJSON(raw)
		if err != nil {
			return l, "", errors.New("not an mrtt://, qwdtt://, wdtt:// or profile link")
		}
		peer, l.Password, hashes, l.ListenPort, l.Name = fromProfile(m, "")
		l.ServerAccess = profileServerAccess(m)
		workerText = field(m, "workers")
	}
	workers, err := parseWorkers(workerText)
	if err != nil {
		return l, "", err
	}
	l.Workers = workers

	host, p, err := net.SplitHostPort(strings.TrimSpace(peer))
	if err != nil {
		host = strings.Trim(strings.TrimSpace(peer), "[]")
	} else if p != "" {
		port = p
	}
	l.PeerHost = host
	l.Hashes = ParseHashes(hashes)
	if l.Hashes == nil {
		l.Hashes = []string{}
	}

	switch {
	case l.PeerHost == "":
		return l, "", errors.New("the link names no server")
	case l.Password == "":
		return l, "", errors.New("the link carries no password")
	case !isPort(port) || (l.ListenPort != "" && !isPort(l.ListenPort)):
		return l, "", errors.New("the link has a port that is not a number")
	// setup.sh hands the password to uci batch, which takes a newline as the
	// end of one command and the start of the next.
	case strings.ContainsFunc(l.PeerHost+l.Password, unicode.IsControl):
		return l, "", errors.New("the link has a control character in its server or password")
	case strings.ContainsFunc(l.ServerAccess, unicode.IsControl):
		return l, "", errors.New("the link has a control character in its server access metadata")
	}
	return l, port, nil
}

func parseWorkers(raw string) (int, error) {
	if raw = strings.TrimSpace(raw); raw == "" {
		return 0, nil
	}
	workers, err := strconv.Atoi(raw)
	if err != nil || workers < 0 || workers > 108 {
		return 0, errors.New("the link has an invalid worker count")
	}
	return workers, nil
}

func readMrttLink(link string) (map[string]string, error) {
	if len(link) > 16_384 {
		return nil, errors.New("mrtt link is too long")
	}
	payload, err := base64.RawURLEncoding.DecodeString(link[len("mrtt://"):])
	if err != nil {
		payload, err = base64.URLEncoding.DecodeString(link[len("mrtt://"):])
	}
	if err != nil || len(payload) < 12+16 {
		return nil, errors.New("unreadable mrtt link")
	}

	key := sha256.Sum256([]byte("mrtt-chiper-key"))
	block, err := aes.NewCipher(key[:])
	if err != nil {
		return nil, fmt.Errorf("open mrtt link: %w", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, fmt.Errorf("open mrtt link: %w", err)
	}
	plain, err := gcm.Open(nil, payload[:gcm.NonceSize()], payload[gcm.NonceSize():], nil)
	if err != nil {
		return nil, errors.New("mrtt link authentication failed")
	}

	query := strings.TrimPrefix(string(plain), "connect?")
	values, err := url.ParseQuery(strings.ReplaceAll(query, "&amp;", "&"))
	if err != nil {
		return nil, fmt.Errorf("unreadable mrtt profile: %w", err)
	}
	version := values.Get("v")
	if version != "2" && version != "3" {
		return nil, errors.New("unsupported mrtt link version")
	}

	host := strings.Trim(values.Get("host"), "[]")
	port := values.Get("peer")
	password := values.Get("password")
	if host == "" || port == "" || !isPort(port) || password == "" ||
		len(password) > 256 || strings.ContainsAny(password, "\r\n|") {
		return nil, errors.New("incomplete mrtt profile")
	}
	if _, _, err := net.SplitHostPort(net.JoinHostPort(host, port)); err != nil {
		return nil, errors.New("invalid mrtt server address")
	}

	serverAccess := values.Get("sa")
	if len(serverAccess) > 2048 || (serverAccess != "" && !json.Valid([]byte(serverAccess))) {
		return nil, errors.New("invalid MRTT server access metadata")
	}

	return map[string]string{
		"host": host, "peer": port, "password": password,
		"name": values.Get("name"), "client": values.Get("client"),
		"workers": values.Get("workers"), "sa": serverAccess,
	}, nil
}

// A profile the Android app exports, as JSON or base64 of it.
func profileJSON(s string) (map[string]any, error) {
	s = strings.TrimSpace(s)
	data := []byte(s)
	if !strings.HasPrefix(s, "{") {
		var err error
		for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding,
			base64.URLEncoding, base64.RawURLEncoding} {
			if data, err = enc.DecodeString(s); err == nil {
				break
			}
		}
		if err != nil {
			return nil, err
		}
	}
	var m map[string]any
	return m, json.Unmarshal(data, &m)
}

func fromProfile(m map[string]any, name string) (peer, pass, hashes, listen, outName string) {
	return field(m, "peer"), first(field(m, "password"), field(m, "pass")),
		first(field(m, "hashes"), field(m, "vkHashes")),
		first(field(m, "port"), field(m, "listenPort")),
		first(field(m, "name"), name)
}

func profileServerAccess(m map[string]any) string {
	return first(field(m, "server_access"), field(m, "serverAccess"), field(m, "sa"))
}

// A JSON value as text, whether the exporter wrote it as a string, a number or
// a list.
func field(m map[string]any, key string) string {
	switch v := m[key].(type) {
	case string:
		return v
	case float64:
		return strconv.FormatInt(int64(v), 10)
	case []any:
		parts := make([]string, 0, len(v))
		for _, e := range v {
			if s, ok := e.(string); ok {
				parts = append(parts, s)
			}
		}
		return strings.Join(parts, ",")
	}
	return ""
}

func first(values ...string) string {
	for _, v := range values {
		if v = strings.TrimSpace(v); v != "" {
			return v
		}
	}
	return ""
}

func isPort(s string) bool {
	if s == "" {
		return true
	}
	n, err := strconv.Atoi(s)
	return err == nil && n > 0 && n < 65536
}
