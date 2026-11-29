/**
 * Tình trạng sản phẩm — dùng chung cho admin panel và storefront.
 * Giá trị `value` phải khớp với check constraint của cột `products.condition` trong Supabase.
 */
export type ProductCondition = 'new' | 'like_new' | 'display' | 'used';

export interface ProductConditionOption {
  value: ProductCondition;
  label: string;
  badgeClass: string;
}

export const PRODUCT_CONDITIONS: ProductConditionOption[] = [
  { value: 'new', label: 'Mới 100%', badgeClass: 'bg-pink text-white' },
  { value: 'like_new', label: 'Like new (99%)', badgeClass: 'bg-gold/30 text-rose' },
  { value: 'display', label: 'Hàng trưng bày', badgeClass: 'bg-green-100 text-green-700' },
  { value: 'used', label: 'Đã qua sử dụng', badgeClass: 'bg-gray-100 text-gray-600' },
];

export const DEFAULT_PRODUCT_CONDITION: ProductCondition = 'new';

export function getProductCondition(value?: string | null): ProductConditionOption {
  return PRODUCT_CONDITIONS.find((c) => c.value === value) ?? PRODUCT_CONDITIONS[0];
}
