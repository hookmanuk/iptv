'use strict';

const { app } = require('@azure/functions');
const { handle } = require('../lib/http');

app.http('session', {
  methods: ['POST'],
  authLevel: 'anonymous',
  route: 'session',
  handler: handle((service, { body }) => service.session(body)),
});

app.http('sessionPassword', {
  methods: ['POST'],
  authLevel: 'anonymous',
  route: 'session/password',
  handler: handle((service, { token, body }) =>
    service.changePassword(token, body),
  ),
});
