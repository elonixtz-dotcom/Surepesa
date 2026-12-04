import express, { Router } from 'express';
import { z } from 'zod';
import { env } from '../../config/env';
import { handleUssd } from './ussd.service';

/**
 * Simulated USSD gateway endpoint (sandbox only): POST /v1/ussd/simulator
 * Accepts the common aggregator shape (form or JSON): sessionId, serviceCode, phoneNumber,
 * text. Replies text/plain "CON …" / "END …". Disabled when simulated rails are off.
 */
export const ussdRouter = Router();
ussdRouter.use(express.urlencoded({ extended: false, limit: '4kb' }));

ussdRouter.post('/simulator', async (req, res) => {
  if (env.SIMULATED_RAILS === 'off') {
    res.status(503).type('text/plain').send('END USSD simulator is disabled on this server');
    return;
  }
  const input = z
    .object({
      sessionId: z.string().min(4).max(100),
      phoneNumber: z.string().min(9).max(16),
      serviceCode: z.string().max(20).optional(),
      text: z.string().max(200).default(''),
    })
    .parse(req.body);
  res.type('text/plain').send(await handleUssd(input));
});
