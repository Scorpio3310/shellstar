package links

import (
	"errors"
	"fmt"
	"net"
	"net/url"
	"strings"
)

// ErrBadURL is wrapped by every reason a target URL is refused.
var ErrBadURL = errors.New("invalid url")

// DefaultMaxURLLength is the longest target accepted when the config does not say.
const DefaultMaxURLLength = 2048

// NormalizeURL checks a link's target and returns it in one spelling, so that the same page is the same URL:
//
//   - only absolute http and https URLs with a host;
//   - no user name or password (a short link must not hand out credentials);
//   - scheme and host in lower case, the default port (80 for http, 443 for https) dropped;
//   - an empty path becomes "/";
//   - the query and fragment are kept as they are.
//
// selfHost, when not empty, is the service's own host: a link to another short link is refused, as chains of
// redirects are how short links get abused.
func NormalizeURL(raw string, maxLength int, selfHost string) (string, error) {
	if maxLength <= 0 {
		maxLength = DefaultMaxURLLength
	}
	text := strings.TrimSpace(raw)
	if text == "" {
		return "", fmt.Errorf("%w: a url is required", ErrBadURL)
	}
	if len(text) > maxLength {
		return "", fmt.Errorf("%w: longer than %d characters", ErrBadURL, maxLength)
	}
	u, err := url.Parse(text)
	if err != nil {
		return "", fmt.Errorf("%w: %s", ErrBadURL, strings.TrimPrefix(err.Error(), "parse "))
	}
	scheme := strings.ToLower(u.Scheme)
	if scheme != "http" && scheme != "https" {
		return "", fmt.Errorf("%w: only http and https links, not %q", ErrBadURL, u.Scheme)
	}
	if u.User != nil {
		return "", fmt.Errorf("%w: a url with a user name or password", ErrBadURL)
	}
	host := strings.ToLower(u.Hostname())
	if host == "" {
		return "", fmt.Errorf("%w: no host", ErrBadURL)
	}
	port := u.Port()
	if (scheme == "http" && port == "80") || (scheme == "https" && port == "443") {
		port = ""
	}
	if selfHost != "" && host == strings.ToLower(selfHost) {
		return "", fmt.Errorf("%w: a link to this service's own links", ErrBadURL)
	}
	u.Scheme = scheme
	if port != "" {
		u.Host = net.JoinHostPort(host, port)
	} else if strings.Contains(host, ":") {
		u.Host = "[" + host + "]"
	} else {
		u.Host = host
	}
	if u.Path == "" && u.RawPath == "" && u.Opaque == "" {
		u.Path = "/"
	}
	return u.String(), nil
}
