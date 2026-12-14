#!/usr/bin/env python3
"""Check protected routes only against a loopback Lambda emulator and synthetic JWT."""
import base64
import hashlib
import hmac
import json
import os
import re
import sys
import time
import urllib.request


def encode(value):
    return base64.urlsafe_b64encode(json.dumps(value, separators=(',', ':')).encode()).decode().rstrip('=')


def main(method, path):
    if method not in ('GET', 'POST') or not re.fullmatch(r'/api/[A-Za-z0-9_/-]+', path):
        raise ValueError('Invalid synthetic protected route')
    header = encode({'alg': 'HS256', 'typ': 'JWT'})
    claims = encode({'sub': 'synthetic-user', 'iss': 'synthetic', 'aud': 'synthetic',
                     'exp': int(time.time()) + 600})
    message = f'{header}.{claims}'
    signature = base64.urlsafe_b64encode(hmac.new(
        os.environ.get('SMOKE_JWT_KEY', 'synthetic-signing-key-do-not-use-for-real').encode(),
        message.encode(), hashlib.sha256).digest()).decode().rstrip('=')
    for bearer, expected in ((None, 401), (f'{message}.{signature}', 403)):
        headers = {'host': 'localhost', 'content-type': 'application/json'}
        if bearer:
            headers['authorization'] = f'Bearer {bearer}'
        event = {'version': '2.0', 'routeKey': f'{method} {path}', 'rawPath': path,
                 'rawQueryString': '', 'headers': headers,
                 'requestContext': {'http': {'method': method, 'path': path,
                                             'protocol': 'HTTP/1.1', 'sourceIp': '127.0.0.1'}},
                 'isBase64Encoded': False}
        if method == 'POST':
            event['body'] = json.dumps({'email': 'synthetic@example.invalid', 'role': 'Member'})
        request = urllib.request.Request('http://127.0.0.1:5096/2015-03-31/functions/function/invocations',
                                         data=json.dumps(event).encode(), method='POST',
                                         headers={'content-type': 'application/json'})
        with urllib.request.urlopen(request, timeout=30) as response:
            result = json.load(response)
        if result.get('statusCode') != expected:
            raise AssertionError(f'Expected {expected}, got {result.get("statusCode")}')
    print('Anonymous request rejected (401); authenticated request lacking tenant permissions rejected (403).')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit('Usage: test_lambda_auth_smoke.py METHOD PATH')
    main(sys.argv[1], sys.argv[2])
