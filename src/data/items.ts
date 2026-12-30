import itemsJson from './items.json';

export type ItemCategory = 'weapon' | 'armor' | 'consumable' | 'material' | 'junk';
export type ItemRarity = 'common' | 'uncommon' | 'rare';

export interface ItemStats {
  damage?: number;      // weapon
  attackSpeed?: number; // weapon, attacks per second
  armor?: number;       // armor
  heal?: number;        // consumable
  radiation?: number;   // consumable, negative removes rads
}

export interface Item {
  id: string;
  name: string;
  category: ItemCategory;
  rarity: ItemRarity;
  value: number;  // scrap
  weight: number; // kg
  description: string;
  stats: ItemStats;
}

// items.json is validated against this shape before it is saved (TS widens JSON strings, so it cannot check the literals).
export const ITEMS = itemsJson as readonly Item[];
export const ITEMS_BY_ID: ReadonlyMap<string, Item> = new Map(ITEMS.map((item) => [item.id, item]));
