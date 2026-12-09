#!/usr/bin/env python3
"""Minimal HTTP CONNECT proxy bound to Bastion private IP, allowlisting only api.telegram.org:443."""
import select
import socket
import sys
import threading

ALLOWED_TARGETS = {("api.telegram.org", 443), ("hc-ping.com", 443)}
BUFFER_SIZE = 16384


def pump(client_sock: socket.socket, upstream_sock: socket.socket) -> None:
    sockets = [client_sock, upstream_sock]
    try:
        while True:
            readable, _, exceptional = select.select(sockets, [], sockets, 60.0)
            if exceptional or not readable:
                break
            for s in readable:
                data = s.recv(BUFFER_SIZE)
                if not data:
                    return
                peer = upstream_sock if s is client_sock else client_sock
                peer.sendall(data)
    finally:
        for s in sockets:
            try:
                s.close()
            except OSError:
                pass


def handle_client(client_sock: socket.socket) -> None:
    try:
        client_sock.settimeout(10.0)
        req = b""
        while b"\r\n\r\n" not in req and len(req) < 8192:
            chunk = client_sock.recv(1024)
            if not chunk:
                client_sock.close()
                return
            req += chunk
        first_line = req.split(b"\r\n", 1)[0].decode("ascii", errors="replace")
        parts = first_line.split()
        if len(parts) < 2 or parts[0].upper() != "CONNECT":
            client_sock.sendall(b"HTTP/1.1 405 Method Not Allowed\r\n\r\n")
            client_sock.close()
            return
        host, _, port_str = parts[1].partition(":")
        target = (host.lower(), int(port_str or "443"))
        if target not in ALLOWED_TARGETS:
            client_sock.sendall(b"HTTP/1.1 403 Forbidden\r\n\r\n")
            client_sock.close()
            return
        upstream = socket.create_connection(target, timeout=10.0)
        client_sock.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        client_sock.settimeout(None)
        upstream.settimeout(None)
        pump(client_sock, upstream)
    except Exception:
        try:
            client_sock.close()
        except OSError:
            pass


def main() -> None:
    bind_host = sys.argv[1]
    bind_port = int(sys.argv[2])
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((bind_host, bind_port))
    server.listen(32)
    while True:
        client_sock, _ = server.accept()
        threading.Thread(target=handle_client, args=(client_sock,), daemon=True).start()


if __name__ == "__main__":
    main()
