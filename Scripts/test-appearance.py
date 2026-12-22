"""Run with Python Playwright and Pillow in WebKit or Chromium.
Drive the same JavaScript embedded in PageScripts, including document start.
"""
import asyncio, os, io, pathlib
from threading import Thread
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from PIL import Image
from playwright.async_api import async_playwright

source = pathlib.Path("Poyolu/PageScripts.swift").read_text()
script = source.split('static let darkPageSource = #"""')[1].split('"""#')[0]
def js(tinted):
    return script.replace('__SHADE__', '#1c1c1c' if tinted else '#000').replace('__INVERT__', '0.89' if tinted else '1.0')

class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_GET(self):
        name = self.path.split('/')[-1]
        if name == 'redirect':
            self.send_response(302)
            self.send_header('Location', '/night')
            self.end_headers()
            return
        bg = {'night':'#141414', 'day':'#fff', 'dynamic':'#fff',
              'root':'transparent', 'blank':'transparent'}.get(name, '#eee')
        canvas = '#141414' if name == 'root' else 'transparent'
        html = f"""<!doctype html><html><head><style>html{{background-color:{canvas}}}
            body{{margin:0;min-height:100vh;background-color:{bg}}}
            body.night{{background-color:#141414}}</style></head>
            <body><img alt="" src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='40' height='40'%3E%3Crect width='40' height='40' fill='red'/%3E%3C/svg%3E">
            <div id="feed"></div><a href="/day" style="display:block;width:100px;height:44px">Next</a></body></html>"""
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(html.encode())

async def run(base):
    async with async_playwright() as pw:
        if os.getenv("ENGINE") == "webkit":
            browser = await pw.webkit.launch()
        else:
            browser = await pw.chromium.launch(executable_path=os.getenv("CHROME_BIN", "/usr/bin/chromium"))
        for tinted in (True,False):
            page = await browser.new_page(viewport={"width":430,"height":800},color_scheme="dark")
            errors = []
            page.on('pageerror',lambda e: errors.append(str(e)))
            await page.add_init_script(script="""window.canvasReports = [];
                Object.defineProperty(window, 'webkit', { configurable: true, value: {
                    messageHandlers: { poyoluNativeCanvas: {
                        postMessage: value => window.canvasReports.push(value)
                    }}
                }});""" + js(tinted).replace('catch (_) { stop(); }','catch (error) { window.appearanceFailure=error.stack; stop(); }'))
            await page.add_init_script(script="""window.flashSamples=[];
                function track(){if(document.body){
                    const s=getComputedStyle(document.body), f=getComputedStyle(document.documentElement).filter;
                    if (s.opacity !== '0') flashSamples.push([s.backgroundColor,f]); }
                    if(flashSamples.length<100) requestAnimationFrame(track);}
                requestAnimationFrame(track);""")
            samples=[]
            async def check(name,dark):
                await page.evaluate("new Promise(ok=>requestAnimationFrame(()=>requestAnimationFrame(()=>ok(1))))")
                count=await page.locator("#poyolu-dark-mode").count()
                assert count == 1, (name, page.url, count, errors, await page.evaluate("({state: document.readyState, controller:window.__poyoluAppearance?.mode,failure:window.appearanceFailure, samples:window.flashSamples?.length, styles:document.styleSheets.length, nav:performance.getEntriesByType('navigation')[0].type})"), (await page.content())[:250])
                filtered = await page.evaluate("getComputedStyle(document.documentElement).filter.includes('invert')")
                assert filtered!=dark,(name,'filter',filtered)
                # Model the native host binding only after commit. Native
                # dark pages should report their exact canvas, never a
                # light/filtered colour or a guessed theme colour.
                expected = [20,20,20] if dark else None
                report = await page.evaluate("""token => {
                    globalThis.__poyoluAppearance.bindCanvas(token);
                    return canvasReports.at(-1)
                }""", name)
                assert report == {'token':name, 'rgb':expected},(name,report)
                pixels=Image.open(io.BytesIO(await page.screenshot())).convert('RGB')
                sample=pixels.getpixel((220,330))
                assert max(sample)<80,(name,'light canvas',sample)
                red=pixels.getpixel((20,20))
                assert red[0]>150 and red[1]<100 and red[2]<100,(name,'media',red)
                frames=await page.evaluate("flashSamples")
                assert frames and not any(bg=='rgb(20, 20, 20)' and 'invert' in f for bg,f in frames),(name,frames)
                samples.append(len(frames))
            for name in ['night','day','blank','root','redirect','dynamic']:
                await page.goto(base+name)
                await check(name,name in ['night','root','redirect'])
            await page.evaluate("document.body.className='night'")
            await page.wait_for_function("canvasReports.at(-1)?.rgb?.join(',') === '20,20,20'")
            assert await page.evaluate("canvasReports.at(-1).token") == 'dynamic'
            await check('late theme',True)
            await page.evaluate("document.body.className=''")
            await page.wait_for_function("canvasReports.at(-1)?.rgb === null")
            assert await page.evaluate("canvasReports.at(-1).token") == 'late theme'
            await check('light again',False)
            await page.reload()
            await check('reload',False)
            # Test history with a user-activated navigation. Chromium can
            # discard adjacent script-only, no-gesture entries when going back.
            await page.goto(base+'night')
            await page.locator("a").click()
            await page.wait_for_url(base+'day')
            await check("follow link",False)
            # Reassert the active preference just as WebTab.didCommit does
            # for a backForward action, including a cached document. Retain
            # the frame samples captured before the commit for flash detection.
            for action, name, path, dark in [(page.go_back, 'back', 'night', True),
                                             (page.go_forward, 'forward', 'day', False)]:
                await action(wait_until='commit')
                await page.wait_for_url(base+path, wait_until='commit', timeout=5000)
                await page.evaluate(js(tinted))
                await page.wait_for_load_state('load')
                await check(name, dark)
            # Reproduce a provisional sheet being lost during restoration.
            await page.evaluate("document.getElementById('poyolu-dark-mode').remove()")
            await page.evaluate(js(tinted))
            await check('reattach', False)
            await page.evaluate(js(not tinted))
            await check('shade',False)
            before_reports=await page.evaluate("canvasReports.length")
            work=await page.evaluate("""async () => {
                let reads=0, real=window.getComputedStyle;
                window.getComputedStyle=(...args)=>{reads++;return real(...args)};
                flashSamples.length=101; await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))); reads=0;
                const t=performance.now();
                for(let i=0;i<1000;i++) document.getElementById("feed").append(document.createElement('span'));
                const elapsed=performance.now()-t;
                await new Promise(r=>setTimeout(r,350)); window.getComputedStyle=real;
                return [reads,elapsed] }""")
            assert work[0]==0,work
            assert await page.evaluate("canvasReports.length") == before_reports
            await page.evaluate("globalThis.__poyoluAppearance.stop()")
            assert await page.locator("#poyolu-dark-mode").count()==0
            assert not errors,errors
            print(f"{'tinted' if tinted else 'black'}: {len(samples)} checks, no sampled flash. 1000 DOM inserts: {work[0]} extra style reads.")
            await page.close()
        await browser.close()
if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            asyncio.run(run(f"http://127.0.0.1:{server.server_port}/"))
        finally:
            server.shutdown()
