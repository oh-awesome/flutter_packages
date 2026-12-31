## in_app_purchase_v3.2.3-ohos-1.0.3 - 2026.12

### Fixed

* `queryProductDetails` no longer fails with error 1001860003 when the requested product IDs do not cover all four product types. Found products are returned and unknown IDs are reported in `notFoundIDs`. ([1937](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1937)).
* `queryProductDetails` no longer fails with error 401 on IAP runtimes that do not support the NONRENEWABLE product type. ([1937](https://gitcode.com/CPF-Flutter/flutter_packages/pull/1937)).

## 1.0.0

* Updates flutter dependences.

## 0.1.0

* Initial open-source release.
