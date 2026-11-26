'use strict';

const { app } = require('@azure/functions');
const { handle } = require('../lib/http');

app.http('sync', {
  methods: ['GET', 'POST'],
  authLevel: 'anonymous',
  route: 'sync',
  handler: handle((service, { method, token, query, body }) =>
    method === 'GET' ? service.pull(token, query) : service.push(token, body),
  ),
});
