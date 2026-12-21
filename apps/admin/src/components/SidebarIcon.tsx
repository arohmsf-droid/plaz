'use client';

import {
  BadgeCheck,
  BarChart3,
  Bike,
  ClipboardCheck,
  FileCheck2,
  FlaskConical,
  FolderTree,
  Landmark,
  LayoutDashboard,
  MessageSquareWarning,
  PackageCheck,
  Percent,
  Repeat,
  ScrollText,
  Settings,
  ShieldAlert,
  ShoppingBag,
  Store,
  Truck,
  Users,
  Warehouse,
} from 'lucide-react';

interface SidebarIconProps {
  name: string;
  className?: string;
}

export function SidebarIcon({ name, className }: SidebarIconProps) {
  switch (name) {
    case 'layout-dashboard':
      return <LayoutDashboard className={className} />;
    case 'store':
      return <Store className={className} />;
    case 'file-check-2':
      return <FileCheck2 className={className} />;
    case 'package-check':
      return <PackageCheck className={className} />;
    case 'folder-tree':
      return <FolderTree className={className} />;
    case 'clipboard-check':
      return <ClipboardCheck className={className} />;
    case 'flask-conical':
      return <FlaskConical className={className} />;
    case 'shield-alert':
      return <ShieldAlert className={className} />;
    case 'badge-check':
      return <BadgeCheck className={className} />;
    case 'shopping-bag':
      return <ShoppingBag className={className} />;
    case 'warehouse':
      return <Warehouse className={className} />;
    case 'truck':
      return <Truck className={className} />;
    case 'bike':
      return <Bike className={className} />;
    case 'percent':
      return <Percent className={className} />;
    case 'landmark':
      return <Landmark className={className} />;
    case 'repeat':
      return <Repeat className={className} />;
    case 'users':
      return <Users className={className} />;
    case 'message-square-warning':
      return <MessageSquareWarning className={className} />;
    case 'bar-chart-3':
      return <BarChart3 className={className} />;
    case 'scroll-text':
      return <ScrollText className={className} />;
    case 'settings':
      return <Settings className={className} />;
    default:
      return <LayoutDashboard className={className} />;
  }
}
