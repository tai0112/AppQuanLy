"use client";

import { PageHeader } from "@/components/shell/shell";
import { PersonalCategories } from "@/features/finance/personal-pages";

export default function CategoriesPage() {
  return (
    <>
      <PageHeader title="Danh mục" subtitle="Danh mục thu / chi và số liệu trong kỳ (thêm, sửa trên ứng dụng)" />
      <PersonalCategories />
    </>
  );
}
