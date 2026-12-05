//go:build desktop

package main

import (
	"bytes"
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"
)

type davClient struct {
	http               *http.Client
	base               *url.URL
	folder             []string
	username, password string
}

// Recheck the resolved address on every cleartext connection, including LAN
// host names. TLS connections use the platform trust store and proxy settings.
func dialLocal(ctx context.Context, network, address string) (net.Conn, error) {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	ips, err := net.DefaultResolver.LookupIPAddr(ctx, host)
	if err != nil {
		return nil, err
	}
	var dialer net.Dialer
	for _, ip := range ips {
		if ip.IP.IsLoopback() || ip.IP.IsPrivate() || ip.IP.IsLinkLocalUnicast() {
			conn, e := dialer.DialContext(ctx, network, net.JoinHostPort(ip.String(), port))
			if e == nil {
				return conn, nil
			}
			err = e
		}
	}
	if err != nil {
		return nil, err
	}
	return nil, errors.New("Public WebDAV servers require HTTPS")
}

type davTransport struct{ secure, local *http.Transport }

func (t davTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.URL.Scheme == "http" {
		return t.local.RoundTrip(r)
	}
	return t.secure.RoundTrip(r)
}
func (t davTransport) CloseIdleConnections() {
	t.secure.CloseIdleConnections()
	t.local.CloseIdleConnections()
}

func newDAVClient(server, folder, username, password string) (*davClient, error) {
	u, err := url.Parse(strings.TrimSpace(server))
	if err != nil || u.Hostname() == "" || (u.Scheme != "https" && u.Scheme != "http") || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
		return nil, errors.New("Invalid WebDAV URL (use a server address without credentials or a query)")
	}
	if strings.Contains(username, ":") {
		return nil, errors.New("A Basic authentication username cannot contain a colon")
	}
	var parts []string
	for _, s := range strings.Split(folder, "/") {
		s = strings.TrimSpace(s)
		if s == "" {
			continue
		}
		if s == "." || s == ".." || strings.Contains(s, "\\") {
			return nil, errors.New("Invalid WebDAV folder")
		}
		parts = append(parts, s)
	}
	secure := http.DefaultTransport.(*http.Transport).Clone()
	local := secure.Clone()
	local.Proxy = nil
	local.DialContext = dialLocal
	client := &http.Client{Timeout: 5 * time.Minute, Transport: davTransport{secure, local}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	return &davClient{client, u, parts, username, password}, nil
}

func (d *davClient) location(depth int, file string) *url.URL {
	parts := append([]string{}, d.folder[:depth]...)
	if file != "" {
		parts = append(parts, file)
	}
	u := d.base.JoinPath(parts...)
	if file == "" && !strings.HasSuffix(u.EscapedPath(), "/") {
		encoded := u.EscapedPath() + "/"
		u.Path += "/"
		u.RawPath = encoded
	}
	return u
}

func (d *davClient) request(ctx context.Context, method string, dest *url.URL, body []byte) (*http.Response, error) {
	authorized := true
	for hops := 0; hops < 6; hops++ {
		r, err := http.NewRequestWithContext(ctx, method, dest.String(), bytes.NewReader(body))
		if err != nil {
			return nil, err
		}
		if authorized && (d.username != "" || d.password != "") {
			r.SetBasicAuth(d.username, d.password)
		}
		switch method {
		case "PROPFIND":
			r.Header.Set("Depth", "1")
			r.Header.Set("Content-Type", "application/xml; charset=utf-8")
		case "PUT":
			r.Header.Set("Content-Type", "application/octet-stream")
		}
		resp, err := d.http.Do(r)
		if err != nil {
			return nil, err
		}
		switch resp.StatusCode {
		case 301, 302, 303, 307, 308:
			next, err := resp.Location()
			resp.Body.Close()
			if err != nil {
				return nil, errors.New("Invalid WebDAV redirect")
			}
			same := strings.EqualFold(next.Host, dest.Host) && next.Scheme == dest.Scheme
			upgrade := dest.Scheme == "http" && next.Scheme == "https" && strings.EqualFold(next.Hostname(), dest.Hostname()) && (next.Port() == "" || next.Port() == "443")
			if next.User != nil || (!same && !upgrade && (method != "GET" || next.Scheme != "https")) {
				return nil, errors.New("Unexpected WebDAV redirect")
			}
			authorized = authorized && (same || upgrade)
			dest = next
		default:
			return resp, nil
		}
	}
	return nil, errors.New("Too many WebDAV redirects")
}

type listedFile struct {
	Name string
	Size int64
} // -1 when the server omits getcontentlength
type davListing struct {
	XMLName   xml.Name `xml:"DAV: multistatus"`
	Responses []struct {
		Href       string `xml:"href"`
		Properties []struct {
			Status string `xml:"status"`
			Length string `xml:"prop>getcontentlength"`
		} `xml:"propstat"`
	} `xml:"response"`
}

func httpStatus(method string, status int) error {
	return fmt.Errorf("WebDAV %s: HTTP %d %s", method, status, http.StatusText(status))
}

func (d *davClient) propfind(ctx context.Context) ([]listedFile, bool, error) {
	const query = `<?xml version="1.0" encoding="UTF-8"?><D:propfind xmlns:D="DAV:"><D:prop><D:getcontentlength/></D:prop></D:propfind>`
	resp, err := d.request(ctx, "PROPFIND", d.location(len(d.folder), ""), []byte(query))
	if err != nil {
		return nil, false, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == 404 || resp.StatusCode == 409 {
		return nil, false, nil
	}
	if resp.StatusCode != 207 && resp.StatusCode != 200 {
		return nil, false, httpStatus("PROPFIND", resp.StatusCode)
	}
	var listing davListing
	if err = xml.NewDecoder(resp.Body).Decode(&listing); err != nil {
		return nil, false, fmt.Errorf("Invalid WebDAV listing: %w", err)
	}
	var result []listedFile
	for _, item := range listing.Responses {
		u, err := url.Parse(strings.TrimSpace(item.Href))
		if err != nil || strings.HasSuffix(u.Path, "/") {
			continue
		}
		size := int64(-1)
		for _, p := range item.Properties {
			status := strings.Fields(p.Status)
			if len(status) > 1 && status[1] != "200" {
				continue
			}
			if n, e := strconv.ParseInt(strings.TrimSpace(p.Length), 10, 64); e == nil && n >= 0 {
				size = n
				break
			}
		}
		result = append(result, listedFile{path.Base(u.Path), size})
	}
	return result, true, nil
}

func (d *davClient) list(ctx context.Context) ([]listedFile, error) {
	items, exists, err := d.propfind(ctx)
	if err != nil || exists {
		return items, err
	}
	for i := range d.folder {
		resp, err := d.request(ctx, "MKCOL", d.location(i+1, ""), nil)
		if err != nil {
			return nil, err
		}
		resp.Body.Close()
		if resp.StatusCode/100 != 2 && resp.StatusCode != 405 {
			return nil, httpStatus("MKCOL", resp.StatusCode)
		}
	}
	items, exists, err = d.propfind(ctx)
	if !exists && err == nil {
		err = errors.New("WebDAV sync folder is unavailable")
	}
	return items, err
}
func (d *davClient) read(ctx context.Context, f syncFile) ([]byte, error) {
	resp, err := d.request(ctx, "GET", d.location(len(d.folder), f.name()), nil)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == 404 || resp.StatusCode == 410 {
		return nil, nil
	}
	if resp.StatusCode != 200 {
		return nil, httpStatus("GET", resp.StatusCode)
	}
	// Read at most one byte beyond the declared file size so a mismatched
	// object can be reported without consuming the rest of its response.
	return io.ReadAll(io.LimitReader(resp.Body, f.Size+1))
}
func (d *davClient) change(ctx context.Context, method string, file syncFile, body []byte) error {
	resp, err := d.request(ctx, method, d.location(len(d.folder), file.name()), body)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 == 2 || (method == "DELETE" && resp.StatusCode == 404) {
		return nil
	}
	return httpStatus(method, resp.StatusCode)
}
