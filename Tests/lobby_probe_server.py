#!/usr/bin/env python3
"""Synthetic local rollback lobby used by the iOS simulator startup check."""
import base64
import hashlib
import json
import socket
import struct
import sys
import time


def read_exact(conn, count):
    result = bytearray()
    while len(result) < count:
        part = conn.recv(count - len(result))
        if not part:
            raise EOFError
        result.extend(part)
    return bytes(result)


def receive(conn):
    first, second = read_exact(conn, 2)
    size = second & 0x7f
    if size == 126:
        size = struct.unpack('!H', read_exact(conn, 2))[0]
    elif size == 127:
        size = struct.unpack('!Q', read_exact(conn, 8))[0]
    if not second & 0x80 or size > 65536:
        raise ValueError('invalid client frame')
    mask = read_exact(conn, 4)
    payload = read_exact(conn, size)
    payload = bytes(value ^ mask[index % 4] for index, value in enumerate(payload))
    if first & 0xf == 8:
        raise EOFError
    return json.loads(payload)


def send(conn, kind, data):
    payload = json.dumps({'type': kind, 'data': data}, separators=(',', ':')).encode()
    if len(payload) < 126:
        header = bytes([0x81, len(payload)])
    else:
        header = bytes([0x81, 126]) + struct.pack('!H', len(payload))
    conn.sendall(header + payload)


with socket.socket() as server:
    server.bind(('127.0.0.1', 0))
    server.listen(1)
    server.settimeout(60)
    with open(sys.argv[1], 'w', encoding='ascii') as port_file:
        port_file.write(str(server.getsockname()[1]))
    conn, _ = server.accept()
    with conn:
        conn.settimeout(60)
        request = bytearray()
        while b'\r\n\r\n' not in request and len(request) < 16384:
            request.extend(read_exact(conn, 1))
        headers = {}
        for line in bytes(request).decode('ascii').split('\r\n')[1:]:
            if ':' in line:
                key, value = line.split(':', 1)
                headers[key.lower()] = value.strip()
        accept = base64.b64encode(hashlib.sha1((headers['sec-websocket-key'] +
            '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
        conn.sendall(('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n'
                      'Connection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + '\r\n\r\n').encode())
        hello = receive(conn)
        assert hello['type'] == 'HELLO'
        data = hello['data']
        assert data['username'] == 'CIPlayer' and data['iceSupported'] is True
        send(conn, 'HELLO_OK', {'userId': 1, 'ice': {'stun': {'host': '127.0.0.1', 'port': 3478}}})
        users = [{'id': 1, 'clientVersion': data['clientVersion']}]
        if len(sys.argv) > 2 and sys.argv[2] == 'spectate':
            users.append({'id': 2, 'clientVersion': data['clientVersion']})
            send(conn, 'PRESENCE_FULL', {'users': users})
            send(conn, 'ROOM_LIST', {'rooms': [{'id': 7, 'hostId': 2, 'name': 'Live fixture',
                'state': 'in_game', 'broadcasting': True, 'matchId': 99,
                'rom': {'name': 'Fixture', 'md5': data['romHashes'][0]}}]})
            while receive(conn)['type'] != 'SPECTATE_START':
                pass
            cheats = b'RMGKCHT1' + struct.pack('<I', 0)
            manifest = b'RMGKPMAN' + struct.pack('<III', 1, 1, len(cheats)) + cheats
            send(conn, 'SPECTATE_BEGIN', {'matchId': 99, 'manifest': base64.b64encode(manifest).decode()})
            send(conn, 'SPECTATE_KEYFRAME', {'matchId': 99, 'frame': 7, 'chunkIndex': 0,
                'chunkCount': 1, 'data': base64.b64encode(b'probe-state').decode()})
            header = bytearray(400)
            header[:4] = b'KRC1'
            header[132:140] = b'Fixture\0'
            header[264:272] = struct.pack('<II', 1, 2)
            frames = (b'\x12\x08\x00' + b'\0' * 8) * 120
            send(conn, 'SPECTATE_DATA', {'matchId': 99, 'offset': 0,
                'data': base64.b64encode(header + frames).decode()})
            while receive(conn)['type'] != 'SPECTATE_STOP':
                pass
            sys.exit(0)
        send(conn, 'PRESENCE_FULL', {'users': users})
        send(conn, 'ROOM_LIST', {'rooms': []})
        while True:
            message = receive(conn)
            if message['type'] == 'ROOM_CREATE':
                room = message['data']
                send(conn, 'ROOM_CREATED', {'roomId': 7})
                send(conn, 'ROOM_STATE', {'id': 7, 'hostId': 1, 'rom': room['rom'],
                     'prediction': 7, 'pacing': 0, 'state': 'waiting',
                     'players': [{'userId': 1, 'iceSupported': True}]})
                time.sleep(3)
                break
