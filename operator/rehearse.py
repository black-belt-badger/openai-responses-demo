"""Independent HTTP peer. Run in a namespace with only loopback enabled."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time

MODEL="gpt-6-luna"
LIMITS=[128,128,512,1024]


def snapshot(i):
    return dict(object="response",id="resp_"+str(i),status="completed",created_at=1,completed_at=2,
                model=MODEL,access_programs=None,error=None,incomplete_details=None,metadata={},
                instructions=None,temperature=1,top_p=1,tools=[],tool_choice="auto",parallel_tool_calls=False,
                usage=dict(input_tokens=LIMITS[i],output_tokens=256,total_tokens=LIMITS[i]+256,
                           input_tokens_details=dict(cached_tokens=0,cache_write_tokens=0),output_tokens_details=dict(reasoning_tokens=0)),
                output=[dict(type="message",id="msg_1",role="assistant",status="completed",
                             content=[dict(type="output_text",text="42" if i==3 else "hello",annotations=[],logprobs=[])])])


class Peer(BaseHTTPRequestHandler):
    def log_message(self,*_):
        pass

    def send(self,value,kind="application/json"):
        raw=value if isinstance(value,bytes) else json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Type",kind)
        self.send_header("Content-Length",str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_POST(self):
        s=self.server
        p=json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.headers["Authorization"]=="Bearer fixture" and p["model"]==MODEL
        i=s.requests.count("generate")
        if self.path=="/v1/responses/input_tokens":
            assert not {"max_output_tokens","store","stream"}.intersection(p)
            s.requests.append("count")
            s.count_body=p
            self.send(dict(object="response.input_tokens",input_tokens=LIMITS[i]+int(s.case==f"limit{i}")))
            return
        assert self.path=="/v1/responses" and s.requests[-1]=="count"
        assert {k:v for k,v in p.items() if k not in ("store","stream","max_output_tokens")}==s.count_body
        assert p["store"] is (i==2) and p["max_output_tokens"]==256
        s.requests.append("generate")
        r=snapshot(i)
        if i==1:
            assert p["stream"] is True
            events=[dict(type="response.output_text.delta",sequence_number=j,item_id="msg_1",output_index=0,
                         content_index=0,delta=chunk,logprobs=[]) for j,chunk in enumerate(["he","xx" if s.case=="sse" else "llo"],1)]
            events.append(dict(type="response.completed",sequence_number=3,response=r))
            self.send(b"".join(b"data: "+json.dumps(e).encode()+b"\n\n" for e in events),"text/event-stream")
        elif i==2:
            assert p["tool_choice"]==dict(type="function",name="double_integer") and not p["parallel_tool_calls"]
            if s.case=="lost":
                self.close_connection=True
                return
            r["output"]=[dict(type="function_call",name="double_integer",call_id="call_fixture",
                              arguments='{"number":"bad"}' if s.case=="badargs" else '{"number":21}')]
            self.send(r)
        else:
            if i==3:
                if s.case=="timeout":
                    time.sleep(31)
                    return
                assert p["input"]==[dict(type="function_call_output",call_id="call_fixture",output="42")]
                assert p["previous_response_id"]=="resp_2" and p["tool_choice"]=="none"
                if s.case in ("wrong","doublefailure"):
                    r["output"][0]["content"][0]["text"]="43"
                if s.case=="usage":
                    r["usage"]["output_tokens"]=257
            self.send(r)

    def do_DELETE(self):
        assert self.path=="/v1/responses/resp_2"
        s=self.server
        s.requests.append("delete")
        self.send(dict(id="other" if s.case in ("delete","doublefailure") else "resp_2",
                       object="response.deleted",deleted=True))


def test(binary):
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1",0),Peer) as peer:
        threading.Thread(target=peer.serve_forever,daemon=True).start()
        for case,counts,gens,cleanup in [
            ("pass",4,4,"confirmed"),("sse",2,2,"unnecessary"),("lost",3,3,"unresolved"),
            ("badargs",3,3,"confirmed"),("timeout",4,4,"confirmed"),("wrong",4,4,"confirmed"),("usage",4,4,"confirmed"),
            ("delete",4,4,"unresolved"),("doublefailure",4,4,"unresolved"),
            *((f"limit{i}",i+1,i,"confirmed" if i==3 else "unnecessary") for i in range(4))]:
            peer.case,peer.requests=case,[]
            journal=Path(tmp)/case
            cmd=[sys.executable,str(Path(__file__).with_name("run.py")),binary,str(journal),"--loopback",str(peer.server_port)]
            result=subprocess.run(cmd,capture_output=True,timeout=45)
            events=[json.loads(line) for line in journal.read_text().splitlines()]
            expected=["count","generate"]*gens + ["count"]*(counts-gens)
            if gens>=3 and case!="lost":
                expected.append("delete")
            assert peer.requests==expected,(case,peer.requests,expected,events[-1])
            assert (result.returncode==0)==(case=="pass") and events[-1]["cleanup"]==cleanup,(case,events[-1])
            if case=="doublefailure":
                assert events[-1]["failure"]
            print(case,counts,gens,cleanup,flush=True)
        peer.shutdown()


if __name__=="__main__":
    test(sys.argv[1])
