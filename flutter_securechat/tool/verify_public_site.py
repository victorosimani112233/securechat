"""Check the published Elçim website with ordinary, read-only HTTPS requests."""
from http.client import HTTPConnection, HTTPSConnection
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import urljoin

SITE = Path(__file__).resolve().parents[1] / 'server_hardened/deploy/site'
HOST = 'elcim.com.tr'
PREFIXES = {'tr': '', 'en': 'en/', 'de': 'de/', 'ar': 'ar/'}
PAGES = ('index', 'privacy', 'terms', 'child-safety', 'delete-account', 'support')
HEADERS = {
    'Strict-Transport-Security': ('max-age=63072000',),
    'X-Content-Type-Options': ('nosniff',),
    'X-Frame-Options': ('DENY',),
    'Referrer-Policy': ('no-referrer',),
    'Cross-Origin-Opener-Policy': ('same-origin',),
    'Cross-Origin-Resource-Policy': ('same-origin',),
    'Permissions-Policy': ('camera=()', 'microphone=()', 'geolocation=()', 'display-capture=()'),
    'Content-Security-Policy': (
        "default-src 'none'", "script-src 'none'", "base-uri 'none'",
        "frame-ancestors 'none'", "form-action 'none'", "style-src 'self'",
    ),
}


class LanguageMenu(HTMLParser):
    def __init__(self):
        super().__init__()
        self.language = None
        self.direction = None
        self.links = {}
        self.active = []

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == 'html':
            self.language = attributes.get('lang')
            self.direction = attributes.get('dir', 'ltr')
        if tag == 'a' and 'hreflang' in attributes:
            code = attributes['hreflang']
            self.links[code] = attributes['href']
            if attributes.get('aria-current') == 'true':
                self.active.append(code)


def verify_language(body, path, language, page):
    menu = LanguageMenu()
    menu.feed(body.decode('utf-8'))
    direction = 'rtl' if language == 'ar' else 'ltr'
    if (menu.language, menu.direction, menu.active) != (language, direction, [language]):
        raise RuntimeError(f'/{path} unexpected language, direction or active link')
    expected = {code: f'/{prefix}{page}.html' for code, prefix in PREFIXES.items()}
    actual = {code: urljoin('/' + path, href) for code, href in menu.links.items()}
    if actual != expected:
        raise RuntimeError(f'/{path} unexpected language links {actual}')


def verify(host, path, mime, source=None):
    connection = HTTPSConnection(host, timeout=12)
    try:
        connection.request('GET', '/' + path)
        response = connection.getresponse()
        if response.status != 200 or response.headers.get_content_type() != mime:
            raise RuntimeError(f'{host}/{path} returned {response.status} {response.getheader("Content-Type")}')
        for name, required in HEADERS.items():
            value = response.getheader(name, '')
            parts = value.split(',' if name == 'Permissions-Policy' else ';')
            if not set(required).issubset(part.strip() for part in parts):
                raise RuntimeError(f'{host}/{path} unexpected {name}')
        body = response.read()
        if source and body != (SITE / source).read_bytes():
            raise RuntimeError(f'{host}/{path} differs from {source}')
        return body
    finally:
        connection.close()


def redirect(host):
    connection = HTTPConnection(host, timeout=12)
    try:
        connection.request('HEAD', '/support')
        response = connection.getresponse()
        if response.status not in (301, 308) or response.getheader('Location') != f'https://{HOST}/support':
            raise RuntimeError(f'{host} HTTP redirect failed')
    finally:
        connection.close()


def main():
    for host in (HOST, 'www.' + HOST):
        redirect(host)
        verify(host, '', 'text/html')
    for language, prefix in PREFIXES.items():
        for page in PAGES:
            path = prefix + page
            source = path + '.html' if page == 'support' else None
            body = verify(HOST, path, 'text/html', source)
            verify_language(body, path, language, page)
            aliases = [path + '.html']
            if page == 'index':
                aliases.append(prefix)
            for alias in aliases:
                if body != verify(HOST, alias, 'text/html'):
                    raise RuntimeError(f'/{alias} differs from /{path}')
    for asset in ('style.css', 'help.css', 'logo.png', 'logo-32.png'):
        verify(HOST, asset, 'text/css' if asset.endswith('.css') else 'image/png', asset)
    verify(HOST, 'health', 'text/plain')
    print('Public website OK: redirects, TLS, headers, pages, language links and assets.')


if __name__ == '__main__':
    main()
