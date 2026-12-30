## in_app_purchase-v3.3.1-ohos-1.0.0 - 2026.11
 
### Added
 
* 3.47 adaptation. ([1798](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1798)).
 
### Fixed
 
* `queryProductDetails` no longer fails with error 1001860003 when the requested product IDs do not cover all four product types. Found products are returned and unknown IDs are reported in `notFoundIDs`. ([1936](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1936)).
* `queryProductDetails` no longer fails with error 401 on IAP runtimes that do not support the NONRENEWABLE product type. ([1936](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1936)).

## in_app_purchase-v3.0.0-ohos-1.0.0 - 2026.8

### Added

* All four product types (CONSUMABLE / NONCONSUMABLE / AUTORENEWABLE / NONRENEWABLE) are now supported uniformly across product query, purchase, restore and finish-purchase flows.
* Adds OHOS native unit tests (`ohos/src/ohosTest`) and Dart unit tests (+1423 lines / 9 files).

### Changed

* Aligns with upstream `in_app_purchase` 3.3.0 and the Flutter 3.44.9-ohos toolchain.
* Adds the `IAP_` error-code prefix to native error callbacks; `createPurchase` now replies with an explicit error on failure.
* Adds null-context / empty-`productId` guards and try/catch fallbacks.
* Clears cached state on `onDetachedFromAbility`, releases resources in order on `teardownMethodChannel`; removes Dart debug code.
* Rewrites README_CN and the IAP Kit docs.

### Fixed

* `START/STOP_OBSERVING_TRANSACTION_QUEUE` now reply correctly instead of hanging.

## 1.0.0

* Updates flutter dependences.

## 0.1.0

* Initial open-source release.
