-- Add browser device registration without rewriting existing devices.
ALTER TYPE "PushDevicePlatform" ADD VALUE IF NOT EXISTS 'WEB';
