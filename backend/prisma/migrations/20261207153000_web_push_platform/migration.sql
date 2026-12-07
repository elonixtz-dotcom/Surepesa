-- Enables Firebase Web Push device enrollment alongside Android and iOS.
ALTER TYPE "PushDevicePlatform" ADD VALUE IF NOT EXISTS 'WEB';
