// Lets node import the web modules as they are: 'three' resolves to the vendored build.
import { register } from 'node:module';
const THREE = new URL('../../vendor/three/three.module.js', import.meta.url).href;
const hook = `export async function resolve(s, c, next) { return s === 'three' ? { url: ${JSON.stringify(THREE)}, shortCircuit: true } : next(s, c); }`;
register('data:text/javascript,' + encodeURIComponent(hook));
