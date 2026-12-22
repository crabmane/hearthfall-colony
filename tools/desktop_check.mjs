// Starts a finished desktop build the way a player would, and checks that it plays:
//
//   node tools/desktop_check.mjs <build.zip or .tar.gz> <folder for pictures and logs>
//
// First the build runs untouched. Then tools/desktop_check.gd starts a colony in it,
// this script closes the window from outside, and the game has to come back with the
// same colony. The time in the game has to be this machine's own local time. Saves go
// to a folder of their own, so nobody's colony is touched.
//
// --weather     also turn the real weather on, which asks two services on the internet
// --any-art     do not insist on the project's pictures and fonts being in the build
// --with=wine   start the build through another program

import { spawn, spawnSync } from "node:child_process";
import dns from "node:dns/promises";
import net from "node:net";
import tls from "node:tls";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const PATIENCE = 300_000;
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const options = process.argv.slice(2).filter((word) => word.startsWith("--"));
const [archive, outFolder] = process.argv.slice(2).filter((word) => !word.startsWith("--"));
if (!archive || !outFolder) {
  console.error("Usage: node tools/desktop_check.mjs <build> <output folder> [--weather] [--any-art] [--with=wine]");
  process.exit(2);
}
const helper = options.find((word) => word.startsWith("--with="))?.slice("--with=".length);
const out = path.resolve(outFolder);
fs.mkdirSync(out, { recursive: true });
const folder = fs.mkdtempSync(path.join(os.tmpdir(), "hearthfall-build-"));
// Where Godot keeps the saves of a game that names its own folder.
const appData = { win32: process.env.APPDATA, darwin: path.join(os.homedir(), "Library", "Application Support") }[process.platform]
  ?? process.env.XDG_DATA_HOME ?? path.join(os.homedir(), ".local", "share");
const saves = path.join(appData, path.basename(folder));

function fail(message) {
  throw new Error(message);
}

/** Runs one of the system's own programs to its end. */
function run(problem, command, ...words) {
  const result = spawnSync(command, words, { encoding: "utf8" });
  if (result.status !== 0) fail(`${problem}: ${result.error?.message ?? result.stderr}`);
}

function unpack() {
  const problem = `${archive} did not unpack`;
  if (!archive.endsWith(".zip")) run(problem, "tar", "-xf", archive, "-C", folder);
  // Windows has a tar of its own that reads zip files. Git brings another that does not.
  else if (process.platform === "win32") run(problem, path.join(process.env.SystemRoot, "System32", "tar.exe"), "-xf", archive, "-C", folder);
  else if (process.platform === "darwin") run(problem, "ditto", "-x", "-k", archive, folder);
  else run(problem, "unzip", "-q", archive, "-d", folder);
}

function findProgram() {
  const inside = fs.readdirSync(folder);
  const place = inside.length === 1 && !inside[0].endsWith(".app") ? path.join(folder, inside[0]) : folder;
  const app = fs.readdirSync(place).find((name) => name.endsWith(".app"));
  if (app) {
    // A Mac calls an app with a broken signature damaged, and offers no way past that.
    if (process.platform === "darwin") run("the app's signature is broken", "codesign", "--verify", "--deep", "--strict", path.join(place, app));
    const programs = path.join(place, app, "Contents", "MacOS");
    return path.join(programs, fs.readdirSync(programs)[0]);
  }
  const name = fs.readdirSync(place).find((entry) => /\.(exe|x86_64|arm64)$/.test(entry));
  return name ? path.join(place, name) : fail("there is no program in the build");
}

function start(program, words, env = {}) {
  const command = helper ? [helper, program] : [program];
  const child = spawn(command[0], [...command.slice(1), ...words], { cwd: path.dirname(program), env: { ...process.env, ...env }, stdio: "ignore" });
  const ended = new Promise((resolve) => {
    child.on("error", (error) => resolve(String(error)));
    child.on("exit", (code, signal) => resolve(signal ?? code));
  });
  return { child, ended };
}

const pause = (time) => new Promise((resolve) => setTimeout(resolve, time));

/** Waits for the game to close by itself, and says so if it does not or closes with an error. */
async function finish({ child, ended }, what, patience = PATIENCE) {
  const result = await Promise.race([ended, pause(patience).then(() => "too long")]);
  if (result === "too long") child.kill("SIGKILL");
  if (result !== 0) fail(`${what}: the game ended with ${result}`);
}

/** What the close button does, sent from outside the game. */
function closeWindow(pid) {
  const words = {
    win32: ["taskkill", "/PID", String(pid)],
    darwin: ["osascript", "-l", "JavaScript", "-e", `ObjC.import("AppKit"); $.NSRunningApplication.runningApplicationWithProcessIdentifier(${pid}).terminate`],
  }[process.platform] ?? ["wmctrl", "-c", "Hearthfall Colony"];
  run("the window could not be asked to close", ...words);
}

function log(name) {
  return ["--log-file", path.join(out, `${name}.log`)];
}

function checkLog(name) {
  const lines = fs.readFileSync(path.join(out, `${name}.log`), "utf8").split("\n");
  // A machine without a sound card is not the build's fault. The game goes on in silence.
  const errors = lines.filter((line, index) => /^(SCRIPT )?ERROR:/.test(line) && !/audio_driver_/.test(lines[index + 1]));
  if (errors.length > 0 && !options.includes("--any-art")) fail(`${name}.log has ${errors.length} errors, first: ${errors[0]}`);
}

function readReport(name) {
  const report = JSON.parse(fs.readFileSync(path.join(out, `${name}.json`), "utf8"));
  if (report.failures.length > 0) fail(report.failures.join("\n"));
  return report;
}

/** The sky follows the clock and the time zone of the machine the game runs on. */
function checkClock(shown) {
  const written = fs.statSync(path.join(out, "first.json")).mtime;
  const [hours, minutes] = shown.split(":").map((part) => Number.parseInt(part, 10));
  const apart = Math.abs(hours * 60 + minutes - written.getHours() * 60 - written.getMinutes());
  if (!(Math.min(apart, 1440 - apart) <= 2)) fail(`the game says ${shown}, and this machine says ${written.toTimeString()}`);
}

// TEMPORARY: the same steps from outside the game, and the pictures in the log.
function step(open, event) {
  return new Promise((resolve) => {
    const start = Date.now();
    const socket = open();
    const end = (result) => resolve({ result, socket, time: Date.now() - start });
    socket.setTimeout(12_000, () => end("timed out"));
    socket.on("error", (error) => end(error.code ?? error.message));
    socket.once(event, () => end("ok"));
  });
}

async function probe() {
  for (const host of ["ipwho.is", "api.open-meteo.com"]) {
    const start = Date.now();
    const addresses = await dns.lookup(host, { all: true, verbatim: true }).catch((error) => [{ address: error.code }]);
    console.log(`PROBE outside: ${host} is ${addresses.map(({ address }) => address)}, ${Date.now() - start} ms`);
    for (const { address } of addresses) {
      const tcp = await step(() => net.connect(443, address), "connect");
      let line = `PROBE   ${address}: ${tcp.result} ${tcp.time} ms`;
      if (tcp.result === "ok") {
        const secure = await step(() => tls.connect({ socket: tcp.socket, servername: host }), "secureConnect");
        const chain = [];
        let card = secure.result === "ok" ? secure.socket.getPeerCertificate(true) : null;
        while (card?.issuer && chain.length < 5) {
          chain.push(card.issuer.CN);
          card = card.issuerCertificate === card ? null : card.issuerCertificate;
        }
        line += `, secure: ${secure.result} ${secure.time} ms, ${secure.socket.getProtocol?.()}, issued by ${chain.join(" < ")}`;
      }
      tcp.socket.destroy();
      console.log(line);
    }
  }
}

function printPictures() {
  for (const name of fs.readdirSync(out).filter((entry) => entry.endsWith(".jpg"))) {
    const text = fs.readFileSync(path.join(out, name)).toString("base64");
    for (let at = 0; at < text.length; at += 4000) console.log(`PICTURE ${name} ${text.slice(at, at + 4000)}`);
  }
}

async function check() {
  for (const name of ["first.json", "return.json", "art.json"]) fs.rmSync(path.join(out, name), { force: true });
  unpack();
  const program = findProgram();
  if (!program.endsWith(".exe")) fs.accessSync(program, fs.constants.X_OK);

  await finish(start(program, ["--quit-after", "200", ...log("untouched")]), "the untouched build", 120_000);
  checkLog("untouched");
  console.log("The untouched build opens and closes.");

  fs.writeFileSync(path.join(path.dirname(program), "override.cfg"), [
    "[application]",
    "config/use_custom_user_dir=true",
    `config/custom_user_dir_name="${path.basename(saves)}"`,
    "[autoload]",
    `DesktopCheck="*${path.join(root, "tools", "desktop_check.gd").replaceAll("\\", "/")}"`,
    "",
  ].join("\n"));
  if (!options.includes("--any-art")) {
    const { assets } = JSON.parse(fs.readFileSync(path.join(root, "assets.lock.json"), "utf8"));
    fs.writeFileSync(path.join(out, "art.json"), JSON.stringify(Object.keys(assets)));
  }

  const askWeather = options.includes("--weather");
  const first = start(program, log("first"), { DESKTOP_CHECK_OUT: out, DESKTOP_CHECK_WEATHER: askWeather ? "yes" : "no" });
  let running = true;
  first.ended.then(() => { running = false; });
  for (let waited = 0; running && waited < PATIENCE && !fs.existsSync(path.join(out, "first.json")); waited += 500) await pause(500);
  if (!fs.existsSync(path.join(out, "first.json"))) {
    first.child.kill("SIGKILL");
    fail("the colony never started");
  }
  const { clock, machine, weather } = readReport("first");
  console.log(JSON.stringify(machine, null, 2));
  checkClock(clock);
  // A weather service that is down is not the build's fault, so this only tells.
  if (askWeather && weather.arrived) console.log(`The real weather arrived: ${weather.shown}.`);
  else if (askWeather) console.log(`${process.env.GITHUB_ACTIONS ? "::warning::" : ""}The real weather did not arrive: ${weather.problem} (${weather.answers.join("; ")})`);
  console.log(["PROBE the game:", ...weather.answers, ...weather.notes].join("\nPROBE "));
  await probe();
  closeWindow(first.child.pid);
  await finish(first, "closing the window", 60_000);
  checkLog("first");
  console.log("A new colony runs, and closing the window ends the game.");

  await finish(start(program, log("return"), { DESKTOP_CHECK_OUT: out, DESKTOP_CHECK_PART: "return" }), "coming back");
  readReport("return");
  checkLog("return");
  console.log("The same colony comes back, full screen works, and the menu saves and quits.");
}

let failed = false;
try {
  await check();
} catch (error) {
  failed = true;
  console.error(`FAILED: ${error.message}`);
}
printPictures();
for (const place of [folder, saves]) fs.rmSync(place, { recursive: true, force: true });
process.exit(failed ? 1 : 0);
