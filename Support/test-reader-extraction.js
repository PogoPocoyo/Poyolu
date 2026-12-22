
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const swift = fs.readFileSync(path.join(__dirname, '../Poyolu/PageScripts.swift'), 'utf8');
const javascript = swift.split('static let readerExtraction = #"""')[1].split('"""#')[0];
const extract = new Function('document', 'window', 'getComputedStyle', 'return ' + javascript.trim());
const ghost = {display:'block',visibility:'visible'};
const escape = t => t.replaceAll('&','&amp;').replaceAll('<','&lt;');
class El {
  constructor(tag, props={}, children=[]) {
    this.tagName=tag.toUpperCase(); this.nodeType=1; this.props=props; this.childNodes=[];
    for(const n of children) this.appendChild(typeof n === 'string' ? {nodeType:3,textContent:n} : n);
  }
  appendChild(n){this.childNodes.push(n);n.parentElement=this}
  get id(){return this.props.id || ''}
  get hidden(){return 'hidden' in this.props}
  get href(){return this.props.href}
  setAttribute(k,v){this.props[k]=v}
  getAttribute(k){return this.props[k] ?? null}
  get textContent(){return this.childNodes.map(x=>x.textContent).join(' ')}
  get innerText(){return this.childNodes.filter(x=>!x.hidden).map(x=>x.innerText ?? x.textContent).join(' ')}
  get innerHTML(){return this.childNodes.map(x=>x.nodeType===3 ? escape(x.textContent) : '<'+x.tagName+'>'+x.innerHTML+'</'+x.tagName+'>').join('')}
  getClientRects(){return this.closest('[hidden]') ? [] : [1]}
  matches(s){const a=s.match(/^\[([\w-]+)(?:="([^"]*)")?\]$/);return a ? a[1] in this.props && (a[2]===undefined || this.props[a[1]]===a[2]) : this.tagName.toLowerCase()===s}
  closest(s){for(let el=this;el;el=el.parentElement){if(s.split(',').map(x=>x.trim()).some(x=>el.matches(x))) return el;}return null}
  contains(other){for(let el=other;el;el=el.parentElement) if(el===this) return true;return false}
  querySelectorAll(s){const all=[];const scan=n=>{for(const c of n.childNodes){if(c.nodeType!==1)continue;if(s.split(',').map(x=>x.trim()).some(x=>c.matches(x)))all.push(c);scan(c)}};scan(this);return all}
}
function page(...children){
  const body = new El('body',{},children);
  const root = new El('html',{},[body]);
  const doc={body,documentElement:root,title:'Fixture', createElement:t=>new El(t),
    createTextNode:t=>({nodeType:3,textContent:t}), querySelectorAll:s=>root.querySelectorAll(s),
    querySelector:s=>root.querySelectorAll(s)[0] || null};
  return JSON.parse(extract(doc,{getComputedStyle:()=>ghost},()=>ghost));
}
{
 const articleText='この記事はブラウザの読みやすい記事表示を確認するためのサンプルです。文字数が少なくても記事本文として抽出できます。'.repeat(2);
 const result=page(new El('article',{},[new El('h1',{},['Sample']),new El('div',{},[articleText]),
      new El('div',{hidden:''},['hidden secret']),new El('script',{},['script secret'])]));
 assert.equal(result.title,'Sample');
 assert.ok(result.text.includes(articleText));
 assert.ok(!result.text.includes('secret'));
}
assert.equal(page(new El('main',{},[new El('a',{href:'https://example.com'},['Link collections are not articles. '.repeat(15)])])).html,'');
{
 const text='Main text '.repeat(35);
 const result=page(new El('div',{hidden:''},[new El('p',{},['Noise '.repeat(200)])]),
   new El('main',{},[new El('article',{},[new El('p',{},[text])])]));
 assert.ok(result.text.includes(text.trim()));
 assert.ok(!result.text.includes('Noise'));
}
console.log('Reader: 3 extraction fixtures passed.');
