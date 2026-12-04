#!/usr/bin/env node
// IronPopper — Zero-Import Pure no_std WebAssembly Host Runner
import fs from 'node:fs';
import path from 'node:path';

const args = process.argv.slice(2);
let noisy = 0, enableRec = 0, enablePi = 0, flags = 0;
let maxVars = 0, maxBody = 0, maxRules = 0, timeoutSteps = 0;
let dir = null;

for (let i = 0; i < args.length; i++) {
  const a = args[i];
  if (a === '--noisy' || a === '-n') noisy = 1;
  else if (a === '--recursion' || a === '-r') enableRec = 1;
  else if (a === '--pi') enablePi = 1;
  else if (a === '--joiner' || a === '-j') flags |= 1;
  else if (a === '--all-opt') flags |= 2;
  else if (a === '--max-vars') maxVars = parseInt(args[++i], 10);
  else if (a === '--max-body') maxBody = parseInt(args[++i], 10);
  else if (a === '--max-rules') maxRules = parseInt(args[++i], 10);
  else if (a === '--timeout-steps') timeoutSteps = parseInt(args[++i], 10);
  else if (!a.startsWith('-')) dir = a;
}

if (!dir) {
  console.error('Usage: node hosts/wasm/run_wasm.mjs [--noisy] <problem_dir>');
  process.exit(2);
}

const wasmPath = path.resolve(path.dirname(new URL(import.meta.url).pathname), '../../build/ironpopper_core.wasm');
const wasmBytes = fs.readFileSync(wasmPath);
const { instance } = await WebAssembly.instantiate(wasmBytes, {});
const exp = instance.exports;
const mem = new Uint8Array(exp.memory.buffer);
const dv = new DataView(exp.memory.buffer);

const exsBytes = fs.readFileSync(path.join(dir, 'exs.pl'));
const bkBytes = fs.readFileSync(path.join(dir, 'bk.pl'));
const biasBytes = fs.readFileSync(path.join(dir, 'bias.pl'));

// Layout in linear memory starting at __heap_base (aligned to 16)
let cursor = Number(exp.__heap_base.value);
const align16 = (x) => (x + 15) & ~15;

cursor = align16(cursor);
const exsPtr = cursor; mem.set(exsBytes, exsPtr); cursor = align16(cursor + exsBytes.length + 1);
const bkPtr = cursor; mem.set(bkBytes, bkPtr); cursor = align16(cursor + bkBytes.length + 1);
const biasPtr = cursor; mem.set(biasBytes, biasPtr); cursor = align16(cursor + biasBytes.length + 1);

// IpSettings (10 x i32 = 40 bytes)
const setPtr = cursor;
dv.setInt32(setPtr + 0, maxVars, true);
dv.setInt32(setPtr + 4, maxBody, true);
dv.setInt32(setPtr + 8, maxRules, true);
dv.setInt32(setPtr + 12, noisy, true);
dv.setInt32(setPtr + 16, enableRec, true);
dv.setInt32(setPtr + 20, enablePi, true);
dv.setInt32(setPtr + 24, 0, true);
dv.setInt32(setPtr + 28, timeoutSteps, true);
dv.setInt32(setPtr + 32, 0, true);
dv.setInt32(setPtr + 36, flags, true);
cursor = align16(cursor + 48);

// IpResult (8 x i32 + 2 x i64 = 48 bytes)
const resPtr = cursor;
cursor = align16(cursor + 64);

// Output buffer (64 KiB)
const outPtr = cursor;
const outCap = 65536;
cursor = align16(cursor + outCap);

// Remaining linear memory is the caller-provided arena!
const arenaPtr = cursor;
const arenaCap = mem.length - arenaPtr;

const rc = exp.ip_solve(
  exsPtr, BigInt(exsBytes.length),
  bkPtr, BigInt(bkBytes.length),
  biasPtr, BigInt(biasBytes.length),
  setPtr,
  arenaPtr, BigInt(arenaCap),
  outPtr, BigInt(outCap),
  resPtr
);

const tp = dv.getInt32(resPtr + 4, true);
const fn = dv.getInt32(resPtr + 8, true);
const tn = dv.getInt32(resPtr + 12, true);
const fp = dv.getInt32(resPtr + 16, true);
const size = dv.getInt32(resPtr + 20, true);
const totalProgs = dv.getInt32(resPtr + 28, true);
const outLen = Number(dv.getBigUint64(resPtr + 32, true));
const arenaPeak = Number(dv.getBigUint64(resPtr + 40, true));

if (rc === 0) {
  const prec = (tp + fp > 0) ? tp / (tp + fp) : 1.0;
  const rec = (tp + fn > 0) ? tp / (tp + fn) : 1.0;
  const hyp = new TextDecoder().decode(mem.subarray(outPtr, outPtr + outLen));
  console.log('********** SOLUTION **********');
  console.log(`Precision:${prec.toFixed(2)} Recall:${rec.toFixed(2)} TP:${tp} FN:${fn} TN:${tn} FP:${fp} Size:${size}`);
  process.stdout.write(hyp);
  console.log('******************************');
  console.log(`WASM Stats: total_programs=${totalProgs} arena_peak=${arenaPeak} bytes`);
} else {
  console.log(`NO SOLUTION (rc=${rc})`);
}
