// CloudWatch Profiles demo app (Node.js). Built-in modules only.
//
// GET /api/report : CPU-bound work. The mode file switches between a slow and a fast version.
// GET /api/wait   : waits 50-200 ms (I/O wait; on-CPU profilers do not see it).
// GET /health     : health check.
'use strict';
const http = require('http');
const fs = require('fs');

const PORT = Number(process.env.PORT || 8082);
const MODE_FILE = process.env.MODE_FILE || '/opt/profiles-demo/node/mode';

function isSlowMode() {
  try {
    return fs.readFileSync(MODE_FILE, 'utf8').trim() === 'slow';
  } catch (e) {
    return false;
  }
}

function generateOrders(n) {
  const orders = [];
  for (let i = 0; i < n; i++) {
    orders.push({
      id: `order-${i}`,
      customer: `customer-${Math.floor(Math.random() * 2000)}`,
      amount: 1 + Math.floor(Math.random() * 9999),
    });
  }
  return orders;
}

// Deliberately slow: Array.includes is O(n), so the loop is O(n^2).
function uniqueCustomersSlow(orders) {
  const seen = [];
  for (const o of orders) {
    if (!seen.includes(o.customer)) seen.push(o.customer);
  }
  return seen;
}

function uniqueCustomersFast(orders) {
  return [...new Set(orders.map((o) => o.customer))];
}

function buildReport(slow) {
  const orders = generateOrders(4000);
  const customers = slow ? uniqueCustomersSlow(orders) : uniqueCustomersFast(orders);
  const total = orders.reduce((sum, o) => sum + o.amount, 0);
  return `customers=${customers.length} total=${total}\n`;
}

http
  .createServer((req, res) => {
    if (req.url.startsWith('/api/report')) {
      res.end(buildReport(isSlowMode()));
    } else if (req.url.startsWith('/api/wait')) {
      setTimeout(() => res.end('waited\n'), 50 + Math.random() * 150);
    } else if (req.url.startsWith('/health')) {
      res.end('ok\n');
    } else {
      res.statusCode = 404;
      res.end();
    }
  })
  .listen(PORT, '127.0.0.1');
