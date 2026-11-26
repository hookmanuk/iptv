'use strict';

const { createService, HttpError } = require('./service');
const { CosmosStore } = require('./store');

/**
 * Bodies are capped well above a full push of 500 small records, and well
 * below anything that would keep a managed Function busy parsing.
 */
const MAX_BODY_CHARS = 4 * 1024 * 1024;

/**
 * A custom header rather than Authorization, which Static Web Apps keeps for
 * its own sign-in.
 */
const TOKEN_HEADER = 'x-sync-token';

let service;

function serviceFromEnvironment() {
  service ??= createService({
    store: new CosmosStore({
      endpoint: process.env.COSMOS_ENDPOINT,
      key: process.env.COSMOS_KEY,
      database: process.env.COSMOS_DATABASE || 'iptv',
    }),
    secret: process.env.TOKEN_SECRET,
  });
  return service;
}

/** Wraps a call to the service as a Functions HTTP handler. */
function handle(call) {
  return async (request, context) => {
    try {
      let body;
      if (request.method !== 'GET') {
        const raw = await request.text();
        if (raw.length > MAX_BODY_CHARS) {
          throw new HttpError(413, 'Request too large.');
        }
        try {
          body = raw.length === 0 ? {} : JSON.parse(raw);
        } catch {
          throw new HttpError(400, 'The body is not JSON.');
        }
      }
      const token = request.headers.get(TOKEN_HEADER);
      const query = Object.fromEntries(request.query.entries());
      const result = await call(serviceFromEnvironment(), {
        token,
        query,
        body,
        method: request.method,
      });
      return { status: 200, jsonBody: result };
    } catch (error) {
      if (error instanceof HttpError) {
        return {
          status: error.status,
          headers: error.headers,
          jsonBody: { error: error.message },
        };
      }
      context.error(error);
      return { status: 500, jsonBody: { error: 'Something went wrong.' } };
    }
  };
}

module.exports = { handle, TOKEN_HEADER };
