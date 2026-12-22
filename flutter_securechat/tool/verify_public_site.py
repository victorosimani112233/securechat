"""Check the published Elçim website with ordinary, read-only HTTPS requests."""
from http.client import HTTPConnection, HTTPSConnection
from pathlib import Path

SITE = Path(__file__).resolve().parents[1] / 'server_hardened/deploy/site'
HOST = 'elcim.com.tr'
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
        if source and response.read() != (SITE / source).read_bytes():
            raise RuntimeError(f'{host}/{path} differs from {source}')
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
    for prefix in ('', 'en/'):
        for page in ('index', 'privacy', 'terms', 'child-safety', 'delete-account'):
            verify(HOST, prefix + page, 'text/html')
    for prefix in ('', 'en/', 'de/', 'ar/'):
        for suffix in ('support', 'support.html'):
            verify(HOST, prefix + suffix, 'text/html', prefix + 'support.html')
    for asset in ('style.css', 'help.css', 'logo.png', 'logo-32.png'):
        verify(HOST, asset, 'text/css' if asset.endswith('.css') else 'image/png', asset)
    verify(HOST, 'health', 'text/plain')
    print('Public website OK: redirects, TLS, headers, pages and support assets.')


if __name__ == '__main__':
    main()
