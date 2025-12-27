#!/usr/bin/env python3
"""
mitmproxy addon script for capturing mobile API calls
This script is used by mobile_api_capture.sh to log all HTTP/HTTPS requests and responses
"""

import sys
import json
from datetime import datetime
from mitmproxy import http
from pathlib import Path

# Output file path (passed as argument or use default)
OUTPUT_FILE = sys.argv[1] if len(sys.argv) > 1 else "/tmp/mitm_capture.txt"

def format_headers(headers):
    """Format HTTP headers for display"""
    return "\n".join([f"  {key}: {value}" for key, value in headers.items()])

def format_body(content, max_length=5000):
    """Format HTTP body content, truncating if too long"""
    try:
        body = content.decode('utf-8', errors='ignore')
        if len(body) > max_length:
            body = body[:max_length] + f"\n... (truncated, original length: {len(content)} bytes)"
        return body
    except:
        return f"<binary content, {len(content)} bytes>"

def request(flow: http.HTTPFlow) -> None:
    """Called when a request is received"""
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    
    with open(OUTPUT_FILE, "a", encoding='utf-8') as f:
        f.write(f"\n{'='*80}\n")
        f.write(f"[{timestamp}] REQUEST\n")
        f.write(f"{'='*80}\n")
        f.write(f"Method: {flow.request.method}\n")
        f.write(f"URL: {flow.request.pretty_url}\n")
        f.write(f"Host: {flow.request.pretty_host}\n")
        f.write(f"Path: {flow.request.path}\n")
        f.write(f"\nHeaders:\n{format_headers(flow.request.headers)}\n")
        
        if flow.request.content:
            f.write(f"\nRequest Body:\n{format_body(flow.request.content)}\n")
        
        f.write(f"{'='*80}\n")

def response(flow: http.HTTPFlow) -> None:
    """Called when a response is received"""
    timestamp = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    
    with open(OUTPUT_FILE, "a", encoding='utf-8') as f:
        f.write(f"\n[{timestamp}] RESPONSE\n")
        f.write(f"{'='*80}\n")
        f.write(f"URL: {flow.request.pretty_url}\n")
        f.write(f"Status Code: {flow.response.status_code}\n")
        f.write(f"Status Message: {flow.response.reason}\n")
        f.write(f"\nHeaders:\n{format_headers(flow.response.headers)}\n")
        
        if flow.response.content:
            f.write(f"\nResponse Body:\n{format_body(flow.response.content)}\n")
        
        f.write(f"{'='*80}\n")
        f.flush()

