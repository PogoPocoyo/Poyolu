import Foundation

/// Best-effort DOM Canvas 2D protection, not an engine-level privacy guarantee.
/// Install at document start in the page world. The caller supplies a random
/// session key derived separately for each top-level site; the same derived key
/// covers the page's child frames. WebGL, workers and OffscreenCanvas are not covered.
enum CanvasPrivacy {
    static func script(seed: UInt32) -> String {
        #"""
        (() => {
          'use strict';
          const key = \#(seed);
          const canvas = globalThis.HTMLCanvasElement?.prototype;
          const context = globalThis.CanvasRenderingContext2D?.prototype;
          if (!canvas || !context) return;
          const apply = Reflect.apply;
          const descriptor = Object.getOwnPropertyDescriptor;
          const define = Object.defineProperty;
          const invoke = (method, receiver, args) => apply(method, receiver, args);
          const read = context.getImageData;
          const write = context.putImageData;
          const attributes = context.getContextAttributes;
          const getContext = canvas.getContext;
          const owner = descriptor(context, 'canvas')?.get;
          const is2D = Object.prototype.isPrototypeOf;
          const contexts = new WeakMap();
          const remember = WeakMap.prototype.set;
          const lookup = WeakMap.prototype.get;
          const create = Document.prototype.createElement;
          const clamped = Uint8ClampedArray;
          const multiply = Math.imul;
          const bytePixels = (image) => image.data instanceof clamped;
          const unsignedHash = (x, y) => {
            let n = key ^ multiply(x, 0x9e3779b1) ^ multiply(y, 0x85ebca77);
            n = multiply(n ^ (n >>> 16), 0x7feb352d);
            n = multiply(n ^ (n >>> 15), 0x846ca68b);
            return (n ^ (n >>> 16)) >>> 0;
          };
          const alter = (image, x, y) => {
            if (!bytePixels(image)) return false;
            const { data, width, height } = image;
            let changed = false;
            for (let row = 0; row < height; row++) {
              for (let col = 0, i = row * width * 4; col < width; col++, i += 4) {
                // Preserve alpha and blank/transparent canvas pixels. A given
                // pixel gets the same change in partial reads and full exports.
                if (data[i + 3] === 0) continue;
                const h = unsignedHash(x + col, y + row);
                if ((h & 7) !== 0) continue;
                const channel = ((h >>> 3) % 3);
                data[i + channel] ^= 1;
                changed = true;
              }
            }
            return changed;
          };
          const replace = (proto, method, implementation) => {
            const saved = descriptor(proto, method);
            if (saved && typeof saved.value === 'function' && saved.configurable) {
              define(proto, method, { ...saved, value: implementation });
            }
          };
          replace(canvas, 'getContext', ({
            getContext(kind) {
              const result = invoke(getContext, this, arguments);
              if (result && invoke(is2D, context, [result])) {
                invoke(remember, contexts, [this, result]);
              }
              return result;
            }
          }).getContext);
          replace(context, 'getImageData', ({
            getImageData(x, y, w, h) {
              if (arguments.length < 4) return invoke(read, this, arguments);
              // Convert once to the Web IDL signed long consumed by getImageData.
              x = x | 0; y = y | 0; w = w | 0; h = h | 0;
              const args = arguments.length > 4 ? [x, y, w, h, arguments[4]] : [x, y, w, h];
              const result = invoke(read, this, args);
              if (owner) invoke(remember, contexts, [invoke(owner, this, []), this]);
              alter(result, w < 0 ? x + w : x, h < 0 ? y + h : y);
              return result;
            }
          }).getImageData);
          const exportSource = (original) => {
            try {
              const source = invoke(lookup, contexts, [original]);
              if (!source || !original.width || !original.height) return original;
              const options = typeof attributes === 'function' ? invoke(attributes, source, []) : {};
              // Leave float and other unusual pixel layouts untouched.
              if (options?.colorType && options.colorType !== 'unorm8') return original;
              const snapshot = invoke(read, source, [0, 0, original.width, original.height,
                { colorSpace: options?.colorSpace || 'srgb' }]);
              if (!alter(snapshot, 0, 0)) return original;
              const copy = invoke(create, document, ['canvas']);
              copy.width = original.width;
              copy.height = original.height;
              const target = invoke(getContext, copy, ['2d',
                { colorSpace: options?.colorSpace || 'srgb', alpha: options?.alpha !== false }]);
              if (!target) return original;
              invoke(write, target, [snapshot, 0, 0]);
              return copy;
            } catch (_) {
              // Leave native export responsible for its own errors (including
              // SecurityError for a tainted canvas) and unsupported contexts.
              return original;
            }
          };
          const toURL = canvas.toDataURL;
          const toBlob = canvas.toBlob;
          replace(canvas, 'toDataURL', ({
            toDataURL() { return invoke(toURL, exportSource(this), arguments); }
          }).toDataURL);
          replace(canvas, 'toBlob', ({
            toBlob(callback) { return invoke(toBlob, exportSource(this), arguments); }
          }).toBlob);
        })();
        """#
    }
}
