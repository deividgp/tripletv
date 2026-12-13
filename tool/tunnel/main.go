// tvtunnel: a WireGuard tunnel that lives entirely in user space and is
// reached through a local HTTP proxy. TripleTV starts it when the VPN is
// needed and points its own HTTP client and mpv at the proxy, so only the
// app's traffic goes through the tunnel: no driver, no admin rights, no
// system VPN.
//
//	tvtunnel -config wg.conf [-listen 127.0.0.1:0]
//
// The config is a standard wg-quick file whose Endpoint is already an IP
// (the app resolves it: a static Go binary on Android has no resolver).
// Once the proxy listens, it prints "LISTEN <addr>" on stdout. It exits when
// stdin is closed, so it never outlives the app.
//
// The proxy speaks CONNECT (https) and absolute-URI requests of any method
// (plain http, keep-alive included). GET /status on the proxy itself returns
// the tunnel's counters as JSON.
package main

import (
	"bufio"
	"context"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httputil"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// plainBind hides the concrete *conn.StdNetBind from wireguard-go, which then
// skips its Linux "sticky sockets" route listener: that binds a NETLINK_ROUTE
// socket, which Android 11+ forbids to apps ("up: permission denied"). A
// user-space tunnel behind a local proxy has no use for it.
type plainBind struct{ conn.Bind }

type peer struct {
	publicKey, presharedKey, endpoint string
	allowedIPs                        []string
	keepalive                         int
}

type config struct {
	privateKey string
	addresses  []netip.Addr
	dns        []netip.Addr
	mtu        int
	peers      []peer
}

func keyHex(b64 string) (string, error) {
	k, err := base64.StdEncoding.DecodeString(strings.TrimSpace(b64))
	if err != nil || len(k) != 32 {
		return "", fmt.Errorf("clave no válida")
	}
	return hex.EncodeToString(k), nil
}

func splitList(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func parseConfig(text string) (*config, error) {
	c := &config{mtu: 1420}
	section := ""
	var cur *peer
	for _, raw := range strings.Split(text, "\n") {
		line := strings.TrimSpace(raw)
		if i := strings.IndexAny(line, "#;"); i >= 0 {
			line = strings.TrimSpace(line[:i])
		}
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") {
			section = strings.ToLower(strings.Trim(line, "[] "))
			if section == "peer" {
				c.peers = append(c.peers, peer{})
				cur = &c.peers[len(c.peers)-1]
			}
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		k, v = strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
		switch section {
		case "interface":
			switch k {
			case "privatekey":
				c.privateKey = v
			case "address":
				for _, a := range splitList(v) {
					if p, err := netip.ParsePrefix(a); err == nil {
						c.addresses = append(c.addresses, p.Addr())
					} else if ip, err := netip.ParseAddr(a); err == nil {
						c.addresses = append(c.addresses, ip)
					}
				}
			case "dns":
				for _, a := range splitList(v) {
					if ip, err := netip.ParseAddr(a); err == nil { // search domains are skipped
						c.dns = append(c.dns, ip)
					}
				}
			case "mtu":
				if n, err := strconv.Atoi(v); err == nil && n >= 1280 {
					c.mtu = n
				}
			}
		case "peer":
			switch k {
			case "publickey":
				cur.publicKey = v
			case "presharedkey":
				cur.presharedKey = v
			case "endpoint":
				cur.endpoint = v
			case "allowedips":
				cur.allowedIPs = splitList(v)
			case "persistentkeepalive":
				cur.keepalive, _ = strconv.Atoi(v)
			}
		}
	}
	if c.privateKey == "" || len(c.addresses) == 0 || len(c.peers) == 0 {
		return nil, errors.New("falta PrivateKey, Address o [Peer]")
	}
	if len(c.dns) == 0 {
		c.dns = []netip.Addr{netip.MustParseAddr("1.1.1.1")}
	}
	return c, nil
}

func (c *config) uapi() (string, error) {
	var b strings.Builder
	pk, err := keyHex(c.privateKey)
	if err != nil {
		return "", fmt.Errorf("PrivateKey: %w", err)
	}
	fmt.Fprintf(&b, "private_key=%s\n", pk)
	for _, p := range c.peers {
		pub, err := keyHex(p.publicKey)
		if err != nil {
			return "", fmt.Errorf("PublicKey: %w", err)
		}
		fmt.Fprintf(&b, "public_key=%s\n", pub)
		if p.presharedKey != "" {
			psk, err := keyHex(p.presharedKey)
			if err != nil {
				return "", fmt.Errorf("PresharedKey: %w", err)
			}
			fmt.Fprintf(&b, "preshared_key=%s\n", psk)
		}
		if p.endpoint == "" {
			return "", errors.New("falta Endpoint")
		}
		fmt.Fprintf(&b, "endpoint=%s\n", p.endpoint)
		keepalive := p.keepalive
		if keepalive == 0 {
			keepalive = 25 // keeps the NAT mapping alive between streams
		}
		fmt.Fprintf(&b, "persistent_keepalive_interval=%d\n", keepalive)
		allowed := p.allowedIPs
		if len(allowed) == 0 {
			allowed = []string{"0.0.0.0/0", "::/0"}
		}
		for _, a := range allowed {
			fmt.Fprintf(&b, "allowed_ip=%s\n", a)
		}
	}
	return b.String(), nil
}

var hopHeaders = []string{"Proxy-Connection", "Proxy-Authorization", "Proxy-Authenticate"}

type proxy struct {
	tnet     *netstack.Net
	dev      *device.Device
	rp       *httputil.ReverseProxy
	start    time.Time
	fallback *net.Resolver
}

// dial connects through the tunnel. Names go to the config's DNS first; if
// it does not know them (filtering DNS such as Proton's free NetShield
// answers "no such host" for many IPTV domains), 1.1.1.1 and 8.8.8.8 are
// asked, also through the tunnel.
func (p *proxy) dial(ctx context.Context, network, addr string) (net.Conn, error) {
	host, port, err := net.SplitHostPort(addr)
	if err != nil || net.ParseIP(host) != nil {
		return p.tnet.DialContext(ctx, network, addr)
	}
	ips, err := p.tnet.LookupContextHost(ctx, host)
	if err != nil || len(ips) == 0 {
		ips, err = p.fallback.LookupHost(ctx, host)
		if err != nil {
			return nil, fmt.Errorf("lookup %s: %w", host, err)
		}
	}
	var last error
	// IPv4 first: many configs have no working IPv6 route.
	for _, v4 := range []bool{true, false} {
		for _, ip := range ips {
			if (net.ParseIP(ip).To4() != nil) != v4 {
				continue
			}
			c, err := p.tnet.DialContext(ctx, network, net.JoinHostPort(ip, port))
			if err == nil {
				return c, nil
			}
			last = err
		}
	}
	if last == nil {
		last = fmt.Errorf("no address for %s", host)
	}
	return nil, last
}

func (p *proxy) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch {
	case r.Method == http.MethodConnect:
		p.connect(w, r)
	case r.URL.IsAbs():
		for _, h := range hopHeaders {
			r.Header.Del(h)
		}
		p.rp.ServeHTTP(w, r)
	case r.URL.Path == "/status":
		p.status(w)
	default:
		http.Error(w, "tvtunnel", http.StatusNotFound)
	}
}

func (p *proxy) connect(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	up, err := p.dial(ctx, "tcp", r.Host)
	cancel()
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	hj, ok := w.(http.Hijacker)
	if !ok {
		up.Close()
		http.Error(w, "no hijack", http.StatusInternalServerError)
		return
	}
	down, buf, err := hj.Hijack()
	if err != nil {
		up.Close()
		return
	}
	_, _ = down.Write([]byte("HTTP/1.1 200 Connection established\r\n\r\n"))
	var once sync.Once
	closeBoth := func() { once.Do(func() { down.Close(); up.Close() }) }
	go func() {
		if n := buf.Reader.Buffered(); n > 0 {
			b, _ := buf.Reader.Peek(n)
			_, _ = up.Write(b)
		}
		_, _ = io.Copy(up, down)
		closeBoth()
	}()
	go func() {
		_, _ = io.Copy(down, up)
		closeBoth()
	}()
}

// status reports the WireGuard counters: the app uses the handshake time to
// know whether the tunnel really works.
func (p *proxy) status(w http.ResponseWriter) {
	out := map[string]int64{"handshake": 0, "rx": 0, "tx": 0, "uptime": int64(time.Since(p.start).Seconds())}
	if s, err := p.dev.IpcGet(); err == nil {
		for _, line := range strings.Split(s, "\n") {
			k, v, _ := strings.Cut(line, "=")
			n, _ := strconv.ParseInt(v, 10, 64)
			switch k {
			case "last_handshake_time_sec":
				if n > out["handshake"] {
					out["handshake"] = n
				}
			case "rx_bytes":
				out["rx"] += n
			case "tx_bytes":
				out["tx"] += n
			}
		}
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(out)
}

func fail(format string, a ...any) {
	fmt.Fprintf(os.Stderr, "ERROR "+format+"\n", a...)
	os.Exit(1)
}

func main() {
	cfgPath := flag.String("config", "", "wg-quick config file")
	listen := flag.String("listen", "127.0.0.1:0", "proxy address")
	verbose := flag.Bool("v", false, "WireGuard log")
	flag.Parse()

	raw, err := os.ReadFile(*cfgPath)
	if err != nil {
		fail("%v", err)
	}
	cfg, err := parseConfig(string(raw))
	if err != nil {
		fail("%v", err)
	}
	uapi, err := cfg.uapi()
	if err != nil {
		fail("%v", err)
	}

	tun, tnet, err := netstack.CreateNetTUN(cfg.addresses, cfg.dns, cfg.mtu)
	if err != nil {
		fail("tun: %v", err)
	}
	level := device.LogLevelError
	if *verbose {
		level = device.LogLevelVerbose
	}
	dev := device.NewDevice(tun, plainBind{conn.NewDefaultBind()}, device.NewLogger(level, "wg: "))
	if err := dev.IpcSet(uapi); err != nil {
		fail("config: %v", err)
	}
	if err := dev.Up(); err != nil {
		fail("up: %v", err)
	}

	p := &proxy{tnet: tnet, dev: dev, start: time.Now()}
	servers := []string{"1.1.1.1:53", "8.8.8.8:53"}
	var next int
	var mu sync.Mutex
	p.fallback = &net.Resolver{
		PreferGo: true,
		Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			mu.Lock()
			server := servers[next%len(servers)]
			next++
			mu.Unlock()
			return tnet.DialContext(ctx, network, server)
		},
	}
	p.rp = &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.Out.URL = pr.In.URL
			pr.Out.Host = pr.In.Host
		},
		Transport: &http.Transport{
			DialContext:           p.dial,
			ForceAttemptHTTP2:     false,
			MaxIdleConnsPerHost:   4,
			IdleConnTimeout:       60 * time.Second,
			ResponseHeaderTimeout: 40 * time.Second,
			DisableCompression:    true,
		},
		FlushInterval: -1, // live streams: pass every byte on at once
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			http.Error(w, err.Error(), http.StatusBadGateway)
		},
	}

	ln, err := net.Listen("tcp", *listen)
	if err != nil {
		fail("listen: %v", err)
	}
	fmt.Printf("LISTEN %s\n", ln.Addr())

	// Exit with the app: stdin is a pipe from it.
	go func() {
		_, _ = io.Copy(io.Discard, bufio.NewReader(os.Stdin))
		dev.Close()
		os.Exit(0)
	}()

	srv := &http.Server{Handler: p, ReadHeaderTimeout: 20 * time.Second}
	if err := srv.Serve(ln); err != nil {
		fail("serve: %v", err)
	}
}
