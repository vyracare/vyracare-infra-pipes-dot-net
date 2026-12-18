#!/usr/bin/env python3
"""Translate loopback HTTP smoke requests to a local Lambda emulator, never a remote endpoint."""
import base64
import http.server
import json
import itertools
import os
import sys
import threading
import urllib.parse
import urllib.request

INSTANCE_COUNT = int(os.environ.get('LAMBDA_EMULATOR_COUNT', '1'))
if INSTANCE_COUNT not in (1, 4):
    raise SystemExit('Only one or four local Lambda instances are allowed')
INSTANCE_NUMBERS = itertools.cycle(range(INSTANCE_COUNT))
INSTANCE_LOCKS = [threading.Lock() for _ in range(INSTANCE_COUNT)]
METRICS_LOCK = threading.Lock()
METRICS = {'active': 0, 'max_active': 0, 'instances': set()}


class Proxy(http.server.BaseHTTPRequestHandler):
    def handle_request(self):
        parsed = urllib.parse.urlsplit(self.path)
        if self.command == 'GET' and parsed.path == '/__test_metrics':
            with METRICS_LOCK:
                payload = json.dumps({'max_active': METRICS['max_active'],
                                      'instances': sorted(METRICS['instances'])}).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        if not parsed.path.startswith('/api/') and parsed.path != '/health':
            self.send_error(400)
            return
        event = {'version': '2.0', 'routeKey': f'{self.command} {parsed.path}', 'rawPath': parsed.path,
                 'rawQueryString': parsed.query, 'headers': dict(self.headers.items()),
                 'requestContext': {'http': {'method': self.command, 'path': parsed.path,
                                             'protocol': 'HTTP/1.1', 'sourceIp': '127.0.0.1'}},
                 'isBase64Encoded': False}
        length = int(self.headers.get('content-length', '0'))
        if length:
            if length > 1024 * 1024:
                self.send_error(413)
                return
            event['body'] = self.rfile.read(length).decode('utf-8')
        instance = next(INSTANCE_NUMBERS)
        request = urllib.request.Request(f'http://127.0.0.1:{5096 + instance}/2015-03-31/functions/function/invocations',
                                         data=json.dumps(event).encode(), method='POST',
                                         headers={'content-type': 'application/json'})
        try:
            # An actual Lambda execution environment handles one invocation at a time.
            with INSTANCE_LOCKS[instance]:
                with METRICS_LOCK:
                    METRICS['active'] += 1
                    METRICS['max_active'] = max(METRICS['max_active'], METRICS['active'])
                    METRICS['instances'].add(instance)
                try:
                    with urllib.request.urlopen(request, timeout=30) as response:
                        result = json.load(response)
                finally:
                    with METRICS_LOCK:
                        METRICS['active'] -= 1
            body = result.get('body') or ''
            data = base64.b64decode(body) if result.get('isBase64Encoded') else body.encode()
            self.send_response(result['statusCode'])
            for name, value in result.get('headers', {}).items():
                if name.lower() not in ('content-length', 'transfer-encoding', 'connection'):
                    self.send_header(name, value)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (OSError, ValueError, KeyError) as error:
            self.send_error(502, str(error))

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_request


if __name__ == '__main__':
    port = int(sys.argv[1])
    if port not in (51901, 51902, 51903, 51906):
        raise SystemExit('Only the fixed synthetic smoke ports are allowed')
    http.server.ThreadingHTTPServer(('127.0.0.1', port), Proxy).serve_forever()
