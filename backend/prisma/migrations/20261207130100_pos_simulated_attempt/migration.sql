-- Distinguish explicit terminal simulations from an external mobile-money payer attempt.
ALTER TYPE "PaymentAttemptMethod" ADD VALUE 'POS_SIMULATED';
