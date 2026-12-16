'use strict';
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const template = fs.readFileSync(path.resolve(__dirname, '../Poyolu/CanvasPrivacy.swift'), 'utf8');
const raw = template.match(/#"""\n([\s\S]+?)\n        """#/);
assert.ok(raw, 'find the actual shipping Swift script');
const source = raw[1].replace('\\#(seed)', 'KEY_MARKER');
assert.notEqual(source, raw[1], 'find the actual seed interpolation');

function exercise(source, assert) {
  function make(seed) {
    class Canvas {
      constructor() { this.width=16; this.height=16; this.ctx=new Context(this); this.blank=false; }
      getContext(kind) { return kind === '2d' ? this.ctx : {webgl: true}; }
      toDataURL() {
        if (this.tainted) throw new Error('SecurityError');
        return this.ctx.pixels ? Array.from(this.ctx.pixels).join(',') : 'native';
      }
      toBlob(callback) { callback(nativeURL.call(this)); }
    }
    class Context {
      constructor(canvas) { this.canvasRef=canvas; }
      get canvas() { return this.canvasRef; }
      getImageData(x,y,w,h,settings) {
        if (this.canvas.tainted) throw new Error('SecurityError');
        if (w===0||h===0) throw new Error('IndexSizeError');
        w=Math.abs(w); h=Math.abs(h);
        const data = new Uint8ClampedArray(w*h*4);
        if (!this.canvas.blank) data.fill(160);
        if (settings?.pixelFormat === 'rgba-float16')
          return {width:w,height:h,data:Float32Array.from(data)};
        return {width:w,height:h,data};
      }
      putImageData(image) { this.pixels=image.data; }
      getContextAttributes() { return {colorSpace:'srgb',alpha:true}; }
    }
    class DocumentMock { createElement() { return new Canvas(); } }
    const nativeURL=Canvas.prototype.toDataURL;
    const nativeRead=Context.prototype.getImageData;
    const install = new Function('globalThis', 'Document', 'document', source.replace('KEY_MARKER', String(seed)));
    install({HTMLCanvasElement:Canvas,CanvasRenderingContext2D:Context}, DocumentMock, new DocumentMock());
    return {Canvas, nativeRead};
  }
  const {Canvas,nativeRead}=make(1234);
  const canvas=new Canvas();
  const context=canvas.getContext('2d');
  const full=context.getImageData(0,0,16,16);
  assert(full.data.some(x=>x!==160),'nonempty output changes');
  assert(Array.from(full.data).join(',')===Array.from(context.getImageData(0,0,16,16).data).join(','),'repeatability');
  assert(nativeRead.call(context,0,0,16,16).data.every(x=>x===160),'original pixels unchanged');
  assert(full.data.every((x,i)=>i % 4 !== 3 || x===160),'preserve alpha');
  assert(full.data.every(x=>x===160||x===161),'at most one bit modified');
  const partial=context.getImageData(3,4,4,4);
  const reversed=context.getImageData(7,8,-4,-4);
  assert(String(partial.data)===String(reversed.data),'negative-size origins');
  for(let row=0;row<4;row++)
    assert(String(partial.data.slice(row*16,row*16+16))===String(full.data.slice((16*(row+4)+3)*4,(16*(row+4)+3)*4+16)),'same pixels in a crop and full read');
  const next=new (make(4567).Canvas)();
  assert(String(next.getContext('2d').getImageData(0,0,16,16).data)!==String(full.data),'new key changes the mask');
  assert(canvas.toDataURL()===String(full.data),'data URL uses protected copy');
  canvas.toBlob(blob=>assert(blob===String(full.data),'blob uses protected copy'));
  const blank=new Canvas(); blank.blank=true;
  assert(blank.getContext('2d').getImageData(0,0,16,16).data.every(x=>x===0),'transparent pixels unchanged');
  const webgl=new Canvas(); webgl.getContext('webgl');
  assert(webgl.toDataURL()==='native','non-2D exports untouched');
  const floating=context.getImageData(0,0,16,16,{pixelFormat:'rgba-float16'});
  assert(floating.data.every(x=>x===160),'unsupported format unchanged');
  canvas.tainted=true;
  const throws=(fn,name) => { try { fn(); } catch (e) { return e.message===name; } return false; };
  assert(throws(()=>canvas.toDataURL(),'SecurityError'),'tainted exports still throw');
  assert(throws(()=>context.getImageData(0,0,16,16),'SecurityError'),'tainted reads still throw');
}

exercise(source, (condition, message) => assert.ok(condition, message));
console.log('Canvas privacy runtime checks passed.');
