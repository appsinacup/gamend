# App Store, Google Play and Steam Payments

The server checks every purchase with the store and grants it once.

![](payments/admin.png)

- **Subscriptions that keep paying out.** Renewals, plan changes, resubscribes and cancellations with time left all follow the store's notifications.
- **Test purchases in production, for named accounts only.** App Review and your testers can buy with sandbox or TestFlight accounts, and everyone else's test purchases are refused.
- **Live on the device.** A purchase and its entitlement reach the client over the socket as soon as they're granted.

[Guide](https://gamend.org/docs/payments) · [Changelog](https://gamend.org/changelog) · [Github](https://github.com/appsinacup/gamend)
