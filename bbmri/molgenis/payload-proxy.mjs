// Passes requests of a focus on to its Beam proxy. In the tasks focus fetches, it
// copies the field `payload` to `query`: the Locator sends the AST as `payload`,
// but focus's `omop` endpoint type reads `query`.
//
//   node payload-proxy.mjs <port> <beam proxy url>
import http from 'node:http';
import { pipeline } from 'node:stream';

const [port, beamProxy] = process.argv.slice(2);
if (!beamProxy) {
  console.error('Usage: node payload-proxy.mjs <port> <beam proxy url>');
  process.exit(2);
}

function withQuery(task) {
  try {
    const body = JSON.parse(Buffer.from(task.body, 'base64'));
    if (!body.payload || body.query) return task;
    return { ...task, body: Buffer.from(JSON.stringify({ ...body, query: body.payload })).toString('base64') };
  } catch {
    return task;
  }
}

http.createServer((request, response) => {
  const upstream = http.request(new URL(request.url, beamProxy), { method: request.method, headers: request.headers }, async (answer) => {
    const fetchesTasks = request.method === 'GET' && request.url.startsWith('/v1/tasks?') && [200, 206].includes(answer.statusCode);
    if (!fetchesTasks) {
      response.writeHead(answer.statusCode, answer.headers);
      pipeline(answer, response, () => {});
      return;
    }
    try {
      const tasks = Buffer.from(JSON.stringify(JSON.parse(Buffer.concat(await answer.toArray())).map(withQuery)));
      const { 'transfer-encoding': _, ...headers } = answer.headers;
      response.writeHead(answer.statusCode, { ...headers, 'content-length': tasks.length }).end(tasks);
    } catch (error) {
      console.error(`Tasks from Beam: ${error.message}`);
      response.writeHead(502).end();
    }
  });
  upstream.on('error', (error) => {
    if (response.headersSent || response.destroyed) return response.destroy();
    console.error(`${beamProxy}: ${error.message}`);
    response.writeHead(502).end();
  });
  response.on('close', () => upstream.destroy());
  request.pipe(upstream);
}).listen(Number(port));
