package main

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestTurnBindingRequestsPinnedServerLease(t *testing.T) {
	type request struct {
		Provider    string `json:"provider"`
		Peer        string `json:"peer"`
		CallSlot    int    `json:"call_slot"`
		CallSession string `json:"call_session"`
	}
	var got request
	var authorization string
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		authorization = r.Header.Get("Authorization")
		if err := json.NewDecoder(r.Body).Decode(&got); err != nil {
			t.Errorf("decode binding request: %v", err)
			return
		}
		fmt.Fprintf(w, `{"username":"turn-user","password":"turn-pass","urls":["turn:192.0.2.1:3478?transport=udp"],"expires_at":%d}`,
			time.Now().Add(time.Hour).Unix())
	}))
	defer server.Close()

	cert := server.TLS.Certificates[0].Certificate[0]
	pin := sha256.Sum256(cert)
	_, port, err := net.SplitHostPort(server.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	metadata := fmt.Sprintf(`{"pin":"sha256/%s","bp":%s,"prov":"vk","bound":["vk"]}`,
		base64.StdEncoding.EncodeToString(pin[:]), port)
	binding, err := newTurnBinding("vpn.example:56000", "profile-password", metadata)
	if err != nil {
		t.Fatal(err)
	}
	binding.endpoint = strings.Replace(binding.endpoint, "vpn.example", "127.0.0.1", 1)

	creds, err := binding.fetch(t.Context(), "", 200)
	if err != nil {
		t.Fatal(err)
	}
	digest := sha256.Sum256([]byte("mrtt-turn-binding\x00vk\x00profile-password"))
	wantGrant := "Bearer " + base64.RawURLEncoding.EncodeToString(digest[:])
	if authorization != wantGrant {
		t.Fatalf("authorization = %q, want derived grant", authorization)
	}
	if got.Provider != "vk" || got.Peer != "vpn.example:56000" || got.CallSlot != 1 || got.CallSession == "" {
		t.Fatalf("binding request = %+v", got)
	}
	if creds.Username != "turn-user" || creds.Password != "turn-pass" ||
		len(creds.ServerAddrs) != 1 || creds.ServerAddrs[0] != "192.0.2.1:3478" {
		t.Fatalf("TURN credentials = %+v", creds)
	}
}

func TestTurnBindingRejectsUnpinnedCertificate(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()

	_, port, err := net.SplitHostPort(server.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	wrongPin := base64.StdEncoding.EncodeToString(make([]byte, sha256.Size))
	metadata := fmt.Sprintf(`{"pin":"sha256/%s","bp":%s,"prov":"vk","bound":["vk"]}`, wrongPin, port)
	binding, err := newTurnBinding("127.0.0.1:56000", "profile-password", metadata)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := binding.fetch(t.Context(), "", 100); err == nil ||
		!strings.Contains(err.Error(), "certificate does not match") {
		t.Fatalf("fetch error = %v, want pin mismatch", err)
	}
}

func TestTurnBindingSkipsExplicitlyUnboundProfile(t *testing.T) {
	binding, err := newTurnBinding("127.0.0.1:56000", "profile-password",
		`{"prov":"vk","bound":[]}`)
	if err != nil {
		t.Fatal(err)
	}
	if binding != nil {
		t.Fatal("unbound profile unexpectedly enabled server binding")
	}
}

func TestTurnBindingAlternatesProvidersWithOtherGrant(t *testing.T) {
	type request struct {
		Provider    string `json:"provider"`
		AltProvider string `json:"alt_provider"`
		AltGrant    string `json:"alt_grant"`
	}
	var requests []request
	var authorizations []string
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var got request
		if err := json.NewDecoder(r.Body).Decode(&got); err != nil {
			t.Errorf("decode binding request: %v", err)
			return
		}
		requests = append(requests, got)
		authorizations = append(authorizations, r.Header.Get("Authorization"))
		fmt.Fprintf(w, `{"username":"turn-user","password":"turn-pass","urls":["turn:192.0.2.1:3478"],"expires_at":%d}`,
			time.Now().Add(time.Hour).Unix())
	}))
	defer server.Close()

	metadata := pinnedTestMetadata(t, server, `"prov":"both","bound":["vk","max"]`)
	binding, err := newTurnBinding("vpn.example:56000", "profile-password", metadata)
	if err != nil {
		t.Fatal(err)
	}
	binding.endpoint = server.URL + "/api/turn-binding"
	for _, streamID := range []int{100, 200} {
		if _, err := binding.fetch(t.Context(), "", streamID); err != nil {
			t.Fatal(err)
		}
	}

	vkGrant := derivedGrant("vk", "profile-password")
	maxGrant := derivedGrant("max", "profile-password")
	want := []request{
		{Provider: "vk", AltProvider: "max", AltGrant: maxGrant},
		{Provider: "max", AltProvider: "vk", AltGrant: vkGrant},
	}
	if len(requests) != len(want) {
		t.Fatalf("got %d requests, want %d", len(requests), len(want))
	}
	for i := range want {
		if requests[i] != want[i] {
			t.Errorf("request %d = %+v, want %+v", i, requests[i], want[i])
		}
	}
	if authorizations[0] != "Bearer "+vkGrant || authorizations[1] != "Bearer "+maxGrant {
		t.Fatalf("authorizations = %v", authorizations)
	}
}

func TestTurnBindingAutoFallbackOnlyWhenNoBindingExists(t *testing.T) {
	for _, status := range []struct {
		code     int
		fallback bool
	}{{http.StatusForbidden, true}, {http.StatusNotFound, true}, {http.StatusInternalServerError, false}} {
		t.Run(fmt.Sprint(status.code), func(t *testing.T) {
			server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				w.WriteHeader(status.code)
			}))
			defer server.Close()

			metadata := pinnedTestMetadata(t, server, `"prov":"vk","bound":["vk"],"auto":1`)
			binding, err := newTurnBinding("127.0.0.1:56000", "profile-password", metadata)
			if err != nil {
				t.Fatal(err)
			}
			binding.endpoint = server.URL + "/api/turn-binding"
			_, err = binding.fetch(t.Context(), "", 100)
			if status.fallback {
				if !errors.Is(err, errNoServerBinding) {
					t.Fatalf("error = %v, want no-binding fallback", err)
				}
			} else if err == nil || errors.Is(err, errNoServerBinding) {
				t.Fatalf("error = %v, want visible server error without fallback", err)
			}
		})
	}
}

func TestConfigureMRTTAuthModeRequiresAndPinsServerBinding(t *testing.T) {
	if err := configureMRTTAuthMode("server", nil); err == nil {
		t.Fatal("server-linked account mode accepted a missing binding")
	}

	binding := &turnBinding{auto: true}
	if err := configureMRTTAuthMode("server", binding); err != nil {
		t.Fatal(err)
	}
	if binding.auto {
		t.Fatal("explicit server-linked account mode still permits a VK Teams fallback")
	}

	if err := configureMRTTAuthMode(vkAuthModeTeams, nil); err != nil {
		t.Fatalf("VK Teams mode rejected: %v", err)
	}
}

func pinnedTestMetadata(t *testing.T, server *httptest.Server, fields string) string {
	t.Helper()
	cert := server.TLS.Certificates[0].Certificate[0]
	pin := sha256.Sum256(cert)
	_, port, err := net.SplitHostPort(server.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	return fmt.Sprintf(`{"pin":"sha256/%s","bp":%s,%s}`,
		base64.StdEncoding.EncodeToString(pin[:]), port, fields)
}

func derivedGrant(provider, password string) string {
	digest := sha256.Sum256([]byte("mrtt-turn-binding\x00" + provider + "\x00" + password))
	return base64.RawURLEncoding.EncodeToString(digest[:])
}
