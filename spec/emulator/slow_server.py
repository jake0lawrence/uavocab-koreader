#!/usr/bin/env python3
"""Accepts a request and answers nothing for a long time."""
import socket
import time

s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 8765))
s.listen(5)
held = []
while True:
    held.append(s.accept())
    time.sleep(0.1)
