"""Bound the archived Responses smoke workflow. Give each approved run a fresh private journal."""
import argparse
import contextlib
import hashlib
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import re
import secrets
import signal
import subprocess
import time

MODEL = "gpt-6-luna"
LIMITS = (128, 128, 512, 1024)
ROUTE = "/v1/responses"


def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def alarm(*_):
    raise TimeoutError("request deadline")


@contextlib.contextmanager
def deadline(seconds):
    check(seconds > 0, "deadline exhausted")
    signal.setitimer(signal.ITIMER_REAL, seconds)
    try:
        yield
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)


def encode(value):
    return json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode()


class Run:
    def __init__(self, args):
        self.journal = args.journal.open("x")
        self.fixture = args.loopback
        self.key = "fixture" if self.fixture else os.environ["OPENAI_API_KEY"]
        self.end = time.monotonic() + 600
        self.turn = self.size = 0
        self.stored = None
        self.storage_attempted = False
        self.failure = None
        self.local_token = secrets.token_hex(32)

    def log(self, event, **fields):
        self.journal.write(json.dumps(dict(event=event, utc=time.time(), **fields)) + "\n")
        self.journal.flush()
        os.fsync(self.journal.fileno())

    @contextlib.contextmanager
    def request(self, method, path, body=b"", cleanup=False):
        check(len(body) <= 8192 and self.size + len(body) <= 65536, "serialized body limit")
        self.size += len(body)
        with deadline(min(30, self.end - time.monotonic() - (0 if cleanup else 30))):
            conn = (http.client.HTTPConnection("127.0.0.1", self.fixture, timeout=30) if self.fixture
                    else http.client.HTTPSConnection("api.openai.com", timeout=30))
            try:
                self.log("intent", method=method, operation=path if not cleanup else "delete",
                         bytes=len(body), sha256=hashlib.sha256(body).hexdigest())
                conn.request(method, path, body or None, {"Authorization":"Bearer " + self.key,
                             "Content-Type":"application/json"})
                result = conn.getresponse()
                check(result.status == 200, "HTTP " + str(result.status))
                yield result
            finally:
                conn.close()

    def generate(self, raw, handler):
        i = self.turn
        check(i < 4 and not self.failure, "generation ledger exhausted")
        p = json.loads(raw)
        check(p["model"] == MODEL and p["store"] is (i == 2) and p["max_output_tokens"] == 256,
              "candidate request drift")
        check(p.get("stream", False) is (i == 1), "stream flag")
        if i >= 2:
            check([t["name"] for t in p["tools"] if t["type"]=="function"] == ["double_integer"]
                  and len(p["tools"]) == 1, "unexpected tool")
        else:
            check("tools" not in p, "unexpected tools")
        if i == 3:
            check(self.stored and p["previous_response_id"] == self.stored and
                  len(p["input"]) == 1 and p["input"][0]["output"] == "42", "tool output mismatch")
        count_body = encode({k:v for k,v in p.items() if k not in ("store","stream","max_output_tokens")})
        with self.request("POST", ROUTE+"/input_tokens", count_body) as reply:
            count = json.loads(reply.read(8193))
            n = count["input_tokens"]
            check(count["object"] == "response.input_tokens" and type(n) is int and n >= 0, "count receipt")
            self.log("count", turn=i+1, tokens=n)
            check(n <= LIMITS[i], "input token ceiling")
        self.turn += 1
        self.storage_attempted |= i == 2
        with self.request("POST", ROUTE, raw) as reply:
            if i == 1:
                check(reply.headers.get_content_type()=="text/event-stream","SSE content type")
                handler.send_response(200)
                handler.send_header("Content-Type","text/event-stream")
                handler.end_headers()
                size = 0
                done = False
                # Preserve event boundaries and pass through every delta to the archived decoder.
                for line in iter(lambda:reply.readline(65537), b""):
                    size += len(line)
                    check(len(line)<=65536 and size<=1048576, "stream too large")
                    if line.startswith(b"data:") and line[5:].strip() != b"[DONE]":
                        event=json.loads(line[5:])
                        if event.get("type") == "response.completed":
                            self.usage(i,event["response"],n)
                            done = True
                    handler.wfile.write(line)
                    handler.wfile.flush()
                check(done, "missing terminal event")
            else:
                data=reply.read(1048577)
                check(len(data)<=1048576, "reply too large")
                response=json.loads(data)
                if i==2:
                    rid=response.get("id","")
                    check(response.get("object")=="response" and re.fullmatch(r"[a-zA-Z0-9_-]{1,256}",rid),
                          "unresolved stored ID")
                    self.stored=rid
                    self.log("stored", id=rid)
                self.usage(i,response,n)
                handler.send_response(200)
                handler.send_header("Content-Type","application/json")
                handler.end_headers()
                handler.wfile.write(data)

    def usage(self,i,response,count):
        usage=response["usage"]
        check(response["model"]==MODEL and type(usage["input_tokens"]) is int and
              0 <= usage["input_tokens"] <= LIMITS[i] and type(usage["output_tokens"]) is int and
              0 <= usage["output_tokens"] <= 256, "model or observed usage outside quote")
        self.log("usage",turn=i+1,preflight=count,usage=usage)

    def cleanup(self):
        if self.stored:
            with self.request("DELETE",ROUTE+"/"+self.stored,cleanup=True) as reply:
                receipt=json.loads(reply.read(8193))
                check(receipt.get("id")==self.stored and receipt.get("object")=="response.deleted"
                      and receipt.get("deleted") is True,"unresolved deletion")
                self.log("deleted",id=self.stored)
            return "confirmed"
        return "unresolved" if self.storage_attempted else "unnecessary"


class Relay(BaseHTTPRequestHandler):
    def log_message(self,*_):
        pass

    def do_POST(self):
        run=self.server.run
        try:
            check(self.path==ROUTE and secrets.compare_digest(self.headers.get("Authorization",""),
                  "Bearer "+run.local_token),"unexpected local caller")
            length=int(self.headers["Content-Length"])
            check(0 < length <= 8192, "body length")
            self.connection.settimeout(30)
            run.generate(self.rfile.read(length),self)
        except Exception as exc:
            run.failure=str(exc) if isinstance(exc,(ValueError,TimeoutError)) else type(exc).__name__
            self.close_connection=True


def main(args):
    os.umask(0o077)
    signal.signal(signal.SIGALRM,alarm)
    run=Run(args)
    cleanup="unresolved"
    with HTTPServer(("127.0.0.1",0),Relay) as server:
        server.run=run
        server.timeout=0.1
        env={k:v for k,v in os.environ.items() if k!="OPENAI_API_KEY"}
        env["OPERATOR_LOCAL_TOKEN"]=run.local_token
        run.log("begin",model=MODEL,binary=hashlib.sha256(args.workflow.read_bytes()).hexdigest())
        proc=subprocess.Popen([args.workflow,str(server.server_port)],env=env)
        try:
            while proc.poll() is None and not run.failure and time.monotonic()<run.end-30:
                server.handle_request()
            if proc.poll()!=0 or run.turn!=4:
                run.failure=run.failure or "workflow failed or deadline reached"
        finally:
            if proc.poll() is None:
                proc.kill()
            proc.wait()
            try:
                cleanup=run.cleanup()
            except Exception as exc:
                run.log("cleanup_error",kind=type(exc).__name__)
            finally:
                run.log("finish",failure=run.failure,cleanup=cleanup)
    return int(bool(run.failure) or cleanup!="confirmed")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("workflow",type=Path)
    parser.add_argument("journal",type=Path)
    mode=parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--loopback",type=int,choices=range(1,65536),metavar="PORT")
    mode.add_argument("--hosted",action="store_true")
    raise SystemExit(main(parser.parse_args()))
