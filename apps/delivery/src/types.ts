export interface DeliveryAssignmentItem {
  id: string;
  shipmentId: string;
  trackingNumber: string;
  type: 'pickup' | 'hub_transfer' | 'last_mile';
  status: 'assigned' | 'accepted' | 'picked_up' | 'in_transit' | 'completed' | 'failed';
  hubName: string;
  hasColdChain: boolean;
  payoutInr: number;
}

export type DeliveryTab = 'home' | 'pickups' | 'hubs' | 'deliveries' | 'earnings' | 'profile';
