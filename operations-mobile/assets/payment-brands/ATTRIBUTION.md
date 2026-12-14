# Merchant payment provider artwork

These assets are copied unchanged from the existing SurePesa POS bundle. They
identify payment providers in the test environment; their presence does not
indicate a live integration, acceptance, or partnership. All marks remain the
property of their owners. Obtain approved artwork before commercial release.

All images are bundled with the merchant app. Rendering a provider mark does
not request an image from an external service.

## Card artwork

- `visa.svg`, `mastercard.svg`, `unionpay.svg`
- Source: https://github.com/aaronfagan/svg-credit-card-payment-icons/tree/main/logo
- License: Apache-2.0; full text is included in `LICENSE-card-artwork.txt`.
- These SVGs are unmodified copies of the artwork already used by the POS app.

## Mobile money and bank artwork

The existing POS source references are preserved below. These brand images are
not covered by the card-artwork Apache license.

| Local file | Existing source reference |
| --- | --- |
| `mpesa.png` | https://commons.wikimedia.org/wiki/File:M-PESA.png |
| `mixx.png` | https://seeklogo.com/vector-logo/568880/mixx-by-yas |
| `airtel.png` | https://seeklogo.com/vector-logo/527192/airtel-money-tanzania |
| `halopesa.png` | https://seeklogo.com/vector-logo/527226/halo-pesa-tanzania |
| `crdb.png` | https://seeklogo.com/vector-logo/356585/crdb-bank-tanzania |

## Neutral placeholders and fallbacks

NBC, NMB, Other bank, and unknown providers use a generic payment-method icon
and a readable name. These are interface placeholders, not recreated official
logos. NBC and NMB have `testAvailable: false` in `providerCatalog`; the parent
screen determines how to describe availability. A provider mark by itself does
not claim that a provider is active or a transaction has occurred.
