const db = require('../db');

function activeSubscription(userId) {
  const row = db.prepare(`
    SELECT s.*, p.name AS plan_name, p.price, p.duration_days
    FROM subscriptions s JOIN plans p ON p.id = s.plan_id
    WHERE s.user_id = ? AND s.expires_at > ?
    ORDER BY s.expires_at DESC LIMIT 1`).get(userId, new Date().toISOString());
  if (!row) return null;
  return {
    planId: row.plan_id,
    planName: row.plan_name,
    price: row.price,
    startsAt: row.starts_at,
    expiresAt: row.expires_at,
    daysLeft: Math.max(0, Math.ceil((new Date(row.expires_at) - Date.now()) / 86400000)),
  };
}

/**
 * Grants a plan to a user. If they already have time left, the new period
 * is stacked on top of the current expiry so renewing early never loses days.
 */
const grantPlan = db.transaction((userId, planId, paymentId) => {
  const plan = db.prepare('SELECT * FROM plans WHERE id = ?').get(planId);
  if (!plan) throw new Error('plan not found');
  const current = db.prepare(
    'SELECT MAX(expires_at) AS exp FROM subscriptions WHERE user_id = ? AND expires_at > ?'
  ).get(userId, new Date().toISOString());
  const start = current && current.exp ? new Date(current.exp) : new Date();
  const end = new Date(start.getTime() + plan.duration_days * 86400000);
  db.prepare(`INSERT INTO subscriptions (user_id, plan_id, payment_id, starts_at, expires_at)
              VALUES (?, ?, ?, ?, ?)`).run(userId, planId, paymentId ?? null, start.toISOString(), end.toISOString());
  return activeSubscription(userId);
});

module.exports = { activeSubscription, grantPlan };
