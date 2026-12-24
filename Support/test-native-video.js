const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const code = fs.readFileSync('Poyolu/PageTools.swift','utf8').match(/static let nativeVideo = #"""([\s\S]*?)"""#/)[1];
const make = (props = {}) => ({
    currentSrc: 'https://example.test/a.mp4', paused: false, currentTime: 12,
    clientWidth: 320, clientHeight: 180, controlsList: {contains: () => false},
    getBoundingClientRect: () => ({width: 320,height: 180,top: 20,bottom:200}),
    ...props
});
const run = videos => {
    const result = vm.runInNewContext(code, {
        document: {title:'Fixture', querySelectorAll: () => videos}, innerHeight: 800
    });
    return result ? JSON.parse(result) : null;
};
assert.equal(run([make()]).position, 12);
assert.equal(run([make({mediaKeys: {}})]), null);
assert.equal(run([make({srcObject: {}})]), null);
assert.equal(run([make({currentSrc:'blob:https://example.test/test'})]), null);
assert.equal(run([make({currentSrc:'http://example.test/test.mp4'})]), null);
assert.equal(run([make({getBoundingClientRect: () => ({width:320,height:180,top:900,bottom:1080})})]), null);
assert.equal(run([make({controlsList: {contains: x => x === 'nodownload'}})]).downloadable, false);
assert.equal(run([make({paused:true,currentSrc:'https://example.test/b.mp4'}),make()]).url,'https://example.test/a.mp4');
assert.equal(run([make({currentTime: Infinity})]).position, 0);
console.log('9 native video detection fixture assertions passed');
