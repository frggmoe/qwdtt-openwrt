package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

var errNoServerBinding = errors.New("no server-bound account is available")

type serverAccess struct {
	Pin      string    `json:"pin"`
	Port     int       `json:"bp"`
	Provider string    `json:"prov"`
	Bound    *[]string `json:"bound"`
	Auto     int       `json:"auto"`
}

type turnBinding struct {
	peer        string
	endpoint    string
	provider    string
	alt         string
	grants      map[string]string
	callSession string
	auto        bool
	client      *http.Client
}

var activeTurnBinding *turnBinding

func configureMRTTAuthMode(mode string, binding *turnBinding) error {
	switch mode {
	case vkAuthModeTeams:
		return nil
	case "server":
		if binding == nil {
			return errors.New("server-linked account mode requires a usable MRTT link binding")
		}
		binding.auto = false
		return nil
	default:
		return fmt.Errorf("unsupported account source %q", mode)
	}
}

func newTurnBinding(peer, password, raw string) (*turnBinding, error) {
	if strings.TrimSpace(raw) == "" {
		return nil, nil
	}
	var access serverAccess
	if err := json.Unmarshal([]byte(raw), &access); err != nil {
		return nil, fmt.Errorf("invalid MRTT server access metadata: %w", err)
	}
	if access.Auto != 1 && access.Bound != nil && len(*access.Bound) == 0 {
		return nil, nil
	}
	if access.Auto != 1 && access.Bound == nil &&
		access.Provider != "vk" && access.Provider != "max" && access.Provider != "ok" && access.Provider != "both" {
		return nil, nil
	}
	if !strings.HasPrefix(access.Pin, "sha256/") || password == "" {
		return nil, errors.New("MRTT server binding requires a pinned certificate and profile password")
	}
	pin, err := base64.StdEncoding.Strict().DecodeString(strings.TrimPrefix(access.Pin, "sha256/"))
	if err != nil || len(pin) != sha256.Size {
		return nil, errors.New("invalid MRTT server certificate pin")
	}
	host, port, err := net.SplitHostPort(peer)
	if err != nil || host == "" || !isPort(port) || port == "" {
		return nil, errors.New("invalid peer address for MRTT server binding")
	}
	apiPort := access.Port
	if apiPort == 0 {
		apiPort = 56002
	}
	if apiPort < 1 || apiPort > 65535 {
		return nil, errors.New("invalid MRTT binding API port")
	}
	apiURL := "https://" + net.JoinHostPort(strings.Trim(host, "[]"), strconv.Itoa(apiPort)) + "/api/turn-binding"
	if parsed, parseErr := url.Parse(apiURL); parseErr != nil || parsed.Hostname() == "" {
		return nil, errors.New("invalid MRTT binding API address")
	}

	bound := make(map[string]bool)
	if access.Bound != nil {
		for _, provider := range *access.Bound {
			switch provider {
			case "vk", "max", "ok":
				bound[provider] = true
			}
		}
	}
	provider := access.Provider
	if provider == "both" {
		if bound["vk"] && bound["max"] {
			provider = "vk"
		} else if bound["vk"] {
			provider = "vk"
		} else if bound["max"] {
			provider = "max"
		} else if bound["ok"] {
			provider = "ok"
		} else {
			provider = "vk"
		}
	}
	if provider != "vk" && provider != "max" && provider != "ok" {
		provider = "vk"
	}
	if access.Bound != nil && len(bound) > 0 && !bound[provider] {
		provider = ""
		for _, candidate := range []string{"vk", "max", "ok"} {
			if bound[candidate] {
				provider = candidate
				break
			}
		}
	}
	if provider == "" || (access.Bound != nil && len(bound) == 0) {
		if access.Auto == 1 {
			return nil, nil
		}
		return nil, errors.New("MRTT server access lists no supported bound provider")
	}

	providers := []string{provider}
	alt := ""
	if access.Provider == "both" && ((bound["vk"] && bound["max"]) || access.Bound == nil) {
		alt = "max"
		if provider == "max" {
			alt = "vk"
		}
		providers = append(providers, alt)
	}
	grants := make(map[string]string, len(providers))
	for _, candidate := range providers {
		digest := sha256.Sum256([]byte("mrtt-turn-binding\x00" + candidate + "\x00" + password))
		grants[candidate] = base64.RawURLEncoding.EncodeToString(digest[:])
	}
	var sessionID [16]byte
	if _, err := rand.Read(sessionID[:]); err != nil {
		return nil, fmt.Errorf("create MRTT call session: %w", err)
	}

	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.TLSClientConfig = &tls.Config{
		MinVersion:         tls.VersionTLS12,
		InsecureSkipVerify: true, // The certificate is verified against the profile's pin below.
		VerifyConnection: func(state tls.ConnectionState) error {
			if len(state.PeerCertificates) == 0 {
				return errors.New("MRTT API did not present a certificate")
			}
			cert := state.PeerCertificates[0]
			now := time.Now()
			certHash := sha256.Sum256(cert.Raw)
			keyHash := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
			match := subtle.ConstantTimeCompare(pin, certHash[:]) | subtle.ConstantTimeCompare(pin, keyHash[:])
			if now.Before(cert.NotBefore) || now.After(cert.NotAfter) || match != 1 {
				return errors.New("MRTT API certificate does not match the profile pin")
			}
			return nil
		},
	}
	client := &http.Client{
		Transport: transport,
		Timeout:   30 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	return &turnBinding{
		peer: peer, endpoint: apiURL, provider: provider, alt: alt, grants: grants,
		callSession: base64.RawURLEncoding.EncodeToString(sessionID[:]),
		auto:        access.Auto == 1, client: client,
	}, nil
}

func (b *turnBinding) fetch(ctx context.Context, _ string, streamID int) (TurnCredentials, error) {
	if b == nil {
		return TurnCredentials{}, errors.New("MRTT server binding is not configured")
	}
	provider := b.provider
	if b.alt != "" && (streamID/100-1)%2 == 1 {
		provider = b.alt
	}
	payload := map[string]any{
		"provider":     provider,
		"peer":         b.peer,
		"call_slot":    streamID/100 - 1,
		"call_session": b.callSession,
	}
	if b.alt != "" {
		altProvider := b.alt
		if provider == b.alt {
			altProvider = b.provider
		}
		payload["alt_provider"] = altProvider
		payload["alt_grant"] = b.grants[altProvider]
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return TurnCredentials{}, fmt.Errorf("encode MRTT binding request: %w", err)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, b.endpoint, bytes.NewReader(body))
	if err != nil {
		return TurnCredentials{}, fmt.Errorf("create MRTT binding request: %w", err)
	}
	req.Header.Set("Authorization", "Bearer "+b.grants[provider])
	req.Header.Set("Content-Type", "application/json")
	resp, err := b.client.Do(req)
	if err != nil {
		return TurnCredentials{}, fmt.Errorf("request MRTT server binding: %w", err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 16<<10))
	if err != nil {
		return TurnCredentials{}, fmt.Errorf("read MRTT server binding response: %w", err)
	}
	if resp.StatusCode != http.StatusOK {
		if b.auto && (resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusNotFound) {
			return TurnCredentials{}, errNoServerBinding
		}
		return TurnCredentials{}, fmt.Errorf("MRTT server binding returned HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(data)))
	}
	var lease struct {
		Username  string   `json:"username"`
		Password  string   `json:"password"`
		URLs      []string `json:"urls"`
		ExpiresAt int64    `json:"expires_at"`
	}
	if err := json.Unmarshal(data, &lease); err != nil {
		return TurnCredentials{}, fmt.Errorf("parse MRTT server binding response: %w", err)
	}
	addresses := turnURLsToAddresses(lease.URLs)
	expires := time.Unix(lease.ExpiresAt, 0).Add(-cacheSafetyMargin)
	if lease.Username == "" || lease.Password == "" || len(addresses) == 0 || !time.Now().Before(expires) {
		return TurnCredentials{}, errors.New("MRTT server returned expired or incomplete TURN credentials")
	}
	return TurnCredentials{
		Username: lease.Username, Password: lease.Password,
		ServerAddrs: addresses, ExpiresAt: expires,
	}, nil
}
